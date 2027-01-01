/*
 * SPDX-License-Identifier: Apache-2.0
 * AERA Browser Audio Bridge v4 for Redmi Note 13 4G (sapphire, SM6225).
 *
 * Calls Qualcomm's libagm.so DIRECTLY in-process inside a forked
 * --agm-worker child:
 *   - NO android.hardware.audio.service_64
 *   - NO aera-agm-service / hwservicemanager / VINTF / ProcessState abort
 *   - Unidirectional non-blocking pipe() so WebKit video NEVER stalls
 *   - Exact 4-GKV profiles verified from sapphire's usecaseKvManager.xml
 *     and ftm_test_config_bengal-idp-snd-card
 *   - Exact card 0 <path name="speaker"> mixer controls via libtinyalsa.so
 *
 * Links ONLY against libc.so and libdl.so.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

static const uid_t kBrowserUid = 99090;
static const uid_t kMediaUid = 99092;
static const uint32_t kMagic = 0x41525041U;
static const uint32_t kRate = 48000U;
static const uint32_t kChannels = 2U;
static const uint32_t kBits = 16U;
static const int kDefaultVolumePercent = 30;
static const char kSocketName[] = "aera-browser-audio-v1";
static const char kBootstrap[] = "/system/bin/aera-audio-bootstrap";
static const char kSelfPath[] = "/system/bin/aera-audio-bridge";
static const char kLogPath[] = "/data/recovery/AERA/logs/audio.log";
static const char kSpeakerBackend[] = "CODEC_DMA-LPAIF_RXTX-RX-1";

/* Exact sapphire GKVs from usecaseKvManager.xml & ftm_test_config */
#define KV_STREAM_RX        0xA1000000U
#define KV_PCM_LL_PLAYBACK  0xA100000EU
#define KV_PCM_DEEP_BUFFER  0xA1000001U
#define KV_INSTANCE         0xAB000000U
#define KV_DEVICE_RX        0xA2000000U
#define KV_SPEAKER          0xA2000001U
#define KV_DEVICEPP_RX      0xAC000000U
#define KV_AUDIO_MBDRC      0xAC000002U

/* Official Qualcomm agm_api.h structs & enums */
struct agm_key_value { uint32_t key; uint32_t value; };
enum { AGM_FORMAT_PCM_S16_LE = 2 };
enum { AGM_DATA_FORMAT_FIXED_POINT = 1 };
enum { AGM_DATA_BLOCKING = 1 };
enum { AGM_SESSION_DEFAULT = 0 };
enum { AGM_DIR_RX = 1 };

struct aif_info {
    char aif_name[32];
    int dir;
};

struct agm_media_config {
    uint32_t rate;
    uint32_t channels;
    int format;
    uint32_t data_format;
};

struct agm_session_config {
    int dir;
    int sess_mode;
    uint32_t start_threshold;
    uint32_t stop_threshold;
    uint8_t codec_pad[32]; /* union agm_session_codec (agm_session_ape_dec = 32 bytes) */
    int data_mode;
    uint32_t sess_flags;
};

struct agm_buffer_config {
    uint32_t count;
    size_t size;
    size_t max_metadata_size;
};

_Static_assert(sizeof(struct aif_info) == 0x24, "aif_info size mismatch");
_Static_assert(sizeof(struct agm_media_config) == 0x10, "agm_media_config size mismatch");
_Static_assert(sizeof(struct agm_session_config) == 0x38, "agm_session_config size mismatch");
_Static_assert(offsetof(struct agm_session_config, data_mode) == 0x30, "data_mode offset mismatch");
_Static_assert(sizeof(struct agm_buffer_config) == 0x18, "agm_buffer_config size mismatch");

struct agm_api {
    int (*init)(void);
    int (*deinit)(void);
    int (*get_aif_info_list)(struct aif_info *, size_t *);
    int (*aif_set_media_config)(uint32_t, struct agm_media_config *);
    int (*aif_set_metadata)(uint32_t, uint32_t, uint8_t *);
    int (*session_set_metadata)(uint32_t, uint32_t, uint8_t *);
    int (*session_aif_set_metadata)(uint32_t, uint32_t, uint32_t, uint8_t *);
    int (*session_aif_connect)(uint32_t, uint32_t, bool);
    int (*session_open)(uint32_t, int, uint64_t *);
    int (*session_set_config)(uint64_t, struct agm_session_config *,
                              struct agm_media_config *, struct agm_buffer_config *);
    int (*session_prepare)(uint64_t);
    int (*session_start)(uint64_t);
    int (*session_write)(uint64_t, void *, size_t *);
    int (*session_stop)(uint64_t);
    int (*session_close)(uint64_t);
};

struct tinyalsa_api {
    void *(*mixer_open)(unsigned);
    void (*mixer_close)(void *);
    void *(*mixer_get_ctl_by_name)(void *, const char *);
    int (*mixer_ctl_set_enum_by_string)(void *, const char *);
    int (*mixer_ctl_set_value)(void *, unsigned, int);
};

static volatile sig_atomic_t g_stop = 0;
static int g_backend_ok = 0;
static int g_agm_disabled = 0;
static void on_stop(int s) { (void)s; g_stop = 1; }

static void log_fmt(const char *fmt, ...) {
    char msg[512];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(msg, sizeof(msg) - 2, fmt, ap);
    va_end(ap);
    if (n < 0) return;
    if (n > (int)sizeof(msg) - 2) n = (int)sizeof(msg) - 2;
    fprintf(stderr, "AERA audio: %s\n", msg);
    int fd = open(kLogPath, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0666);
    if (fd >= 0) {
        msg[n++] = '\n';
        (void)write(fd, msg, (size_t)n);
        close(fd);
    }
}

static void on_crash_sig(int sig, siginfo_t *info, void *uctx) {
    (void)uctx;
    char buf[128];
    const char *name = (sig == SIGSEGV) ? "SIGSEGV" :
                       (sig == SIGABRT) ? "SIGABRT" :
                       (sig == SIGBUS)  ? "SIGBUS"  :
                       (sig == SIGILL)  ? "SIGILL"  : "SIG?";
    uintptr_t addr = info ? (uintptr_t)info->si_addr : 0;
    int len = snprintf(buf, sizeof(buf), "worker: CRASH %s addr=0x%lx\n",
                       name, (unsigned long)addr);
    if (len > 0) {
        int fd = open(kLogPath, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0666);
        if (fd >= 0) { (void)write(fd, buf, (size_t)len); close(fd); }
        (void)write(STDERR_FILENO, buf, (size_t)len);
    }
    _exit(128 + sig);
}

static void install_crash_handlers(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = on_crash_sig;
    sa.sa_flags = SA_SIGINFO | SA_RESETHAND;
    sigaction(SIGSEGV, &sa, NULL);
    sigaction(SIGABRT, &sa, NULL);
    sigaction(SIGBUS, &sa, NULL);
    sigaction(SIGILL, &sa, NULL);
}

/* Exact metadata.c wire format: num_gkv, gkv[], num_ckv, ckv[], prop_id, num_props, props[] */
static uint32_t pack_meta(uint8_t *out, const struct agm_key_value *gkv, uint32_t ngkv,
                          const struct agm_key_value *ckv, uint32_t nckv) {
    uint8_t *p = out;
    memcpy(p, &ngkv, 4); p += 4;
    if (ngkv) { memcpy(p, gkv, ngkv * 8); p += ngkv * 8; }
    memcpy(p, &nckv, 4); p += 4;
    if (nckv) { memcpy(p, ckv, nckv * 8); p += nckv * 8; }
    uint32_t zero = 0;
    memcpy(p, &zero, 4); p += 4; /* prop_id */
    memcpy(p, &zero, 4); p += 4; /* num_props */
    return (uint32_t)(p - out);
}

static int read_all(int fd, void *data, size_t size) {
    uint8_t *bytes = (uint8_t *)data;
    size_t done = 0;
    while (done < size) {
        ssize_t count = read(fd, bytes + done, size - done);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return 0;
        done += (size_t)count;
    }
    return 1;
}

/* Logarithmic -56..0 dB taper for sapphire's loud dual fs1815 speakers (0 = mute). */
static const int32_t kGainQ15[101] = {
    0, 55, 59, 63, 67, 72, 76, 82, 87, 93,
    99, 106, 113, 120, 128, 137, 146, 155, 166, 177,
    189, 201, 215, 229, 244, 260, 278, 296, 316, 337,
    359, 383, 409, 436, 465, 496, 529, 564, 602, 642,
    685, 730, 779, 831, 886, 945, 1008, 1075, 1147, 1223,
    1304, 1391, 1484, 1583, 1688, 1801, 1921, 2049, 2185, 2330,
    2486, 2651, 2828, 3016, 3217, 3431, 3660, 3903, 4163, 4441,
    4736, 5052, 5388, 5747, 6130, 6538, 6973, 7438, 7933, 8461,
    9025, 9626, 10267, 10951, 11680, 12458, 13287, 14172, 15116, 16123,
    17196, 18342, 19563, 20866, 22255, 23738, 25318, 27005, 28803, 30721,
    32767,
};

static int read_volume(void) {
    int fd = open("/tmp/aera-audio-volume", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return kDefaultVolumePercent;
    char buf[8];
    memset(buf, 0, sizeof(buf));
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return kDefaultVolumePercent;
    int v = atoi(buf);
    if (v < 0) v = 0;
    if (v > 100) v = 100;
    return v;
}

static void set_enum(const struct tinyalsa_api *ta, void *m, const char *name, const char *val) {
    if (!m || !ta->mixer_get_ctl_by_name || !ta->mixer_ctl_set_enum_by_string) return;
    void *c = ta->mixer_get_ctl_by_name(m, name);
    if (!c) return;
    int r = ta->mixer_ctl_set_enum_by_string(c, val);
    if (r != 0) log_fmt("mixer0 enum '%s'='%s' err=%d", name, val, r);
}

static void set_val(const struct tinyalsa_api *ta, void *m, const char *name, int val) {
    if (!m || !ta->mixer_get_ctl_by_name || !ta->mixer_ctl_set_value) return;
    void *c = ta->mixer_get_ctl_by_name(m, name);
    if (!c) return;
    int r = ta->mixer_ctl_set_value(c, 0, val);
    if (r != 0) log_fmt("mixer0 val '%s'=%d err=%d", name, val, r);
}

static void apply_speaker_path(const struct tinyalsa_api *ta, void *m0, int enable) {
    if (!m0) return;
    if (enable) {
        /* Exact sapphire fs1815 stereo speaker path verified from live tinymix -D 0:
         * fs1815 rejects "Invariable" (mode 11); "Music" (mode 0) + FSM_Init=1 + FSM_Scene=0
         * must be set BEFORE enabling AUX_RDAC / EAR_RDAC so POST_PMU powers both amps. */
        set_val(ta, m0, "FSM_Init", 1);
        set_val(ta, m0, "FSM_Scene", 0);
        set_enum(ta, m0, "EAR EXT SPK MODE", "Music");
        set_enum(ta, m0, "AUX EXT SPK MODE", "Music");
        set_enum(ta, m0, "EAR PA GAIN", "G_0_DB");
        set_enum(ta, m0, "AUX PATH Mode", "HP_MODE");
        set_enum(ta, m0, "RX_MACRO RX2 MUX", "AIF2_PB");
        set_enum(ta, m0, "RX_MACRO RX3 MUX", "AIF2_PB");
        set_enum(ta, m0, "RX INT0_1 MIX1 INP1", "RX2");
        set_enum(ta, m0, "RX INT2_1 MIX1 INP0", "RX3");
        set_enum(ta, m0, "RX INT0 DEM MUX", "CLSH_DSM_OUT");
        set_enum(ta, m0, "RDAC3_MUX", "RX1");
        set_enum(ta, m0, "RX_EAR Mode", "ON");
        set_val(ta, m0, "AUX_RDAC Switch", 1);
        set_val(ta, m0, "EAR_RDAC Switch", 1);
        log_fmt("worker: card0 speaker path enabled (Music + FSM_Init=1)");
    } else {
        set_val(ta, m0, "AUX_RDAC Switch", 0);
        set_val(ta, m0, "EAR_RDAC Switch", 0);
        set_enum(ta, m0, "RX_EAR Mode", "OFF");
        set_enum(ta, m0, "EAR EXT SPK MODE", "Off");
        set_enum(ta, m0, "AUX EXT SPK MODE", "Off");
        set_enum(ta, m0, "AUX PATH Mode", "NORMAL_MODE");
        set_enum(ta, m0, "RX_MACRO RX2 MUX", "ZERO");
        set_enum(ta, m0, "RX_MACRO RX3 MUX", "ZERO");
        set_enum(ta, m0, "RX INT0_1 MIX1 INP1", "ZERO");
        set_enum(ta, m0, "RX INT2_1 MIX1 INP0", "ZERO");
        set_enum(ta, m0, "RX INT0 DEM MUX", "NORMAL_DSM_OUT");
    }
}

static void *dlopen_first(const char *const *paths, int flags) {
    for (int i = 0; paths[i]; i++) {
        void *h = dlopen(paths[i], flags);
        if (h) {
            log_fmt("worker: loaded %s", paths[i]);
            return h;
        }
        log_fmt("worker: dlopen %s failed: %s", paths[i], dlerror());
    }
    return NULL;
}

static void dump_diag_to_log(const char *reason) {
    char cmd[2048];
    int pid = (int)getpid();
    log_fmt("worker: === DIAG (%s) pid=%d ===", reason, pid);
    snprintf(cmd, sizeof(cmd),
        "{"
        " unset LD_LIBRARY_PATH LD_PRELOAD;"
        " echo \"soc_id=$(cat /sys/devices/soc0/soc_id 2>/dev/null) card_state=$(cat /sys/kernel/snd_card/card_state 2>/dev/null)\";"
        " echo \"cards: $(tr '\\n' ' ' < /proc/asound/cards 2>/dev/null)\";"
        " echo \"acdb: $(ls /vendor/etc/acdbdata/bengal_idp 2>&1 | tr '\\n' ' ')\";"
        " echo \"delta: $(ls -ld /data/vendor/audio/acdbdata/delta 2>&1)\";"
        " echo \"devs: $(ls -l /dev/aud_pasthru_adsp /dev/dma_heap/qcom,audio-ml /dev/snd/controlC0 2>&1 | tr '\\n' ' ')\";"
        " echo \"svcs: pd=$(getprop init.svc.aera-pd-mapper) adsp=$(getprop init.svc.aera-audioadsprpcd) dsp=$(getprop init.svc.aera-dspservice)\";"
        " echo \"adsp_state=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)\";"
        " /system/bin/logcat -d -v time > /data/recovery/AERA/logs/logcat-worker.log 2>&1;"
        " chmod 0666 /data/recovery/AERA/logs/logcat-worker.log 2>/dev/null || true;"
        " echo \"--- logcat pid=%d ---\";"
        " grep \"( *%d)\" /data/recovery/AERA/logs/logcat-worker.log | tail -n 60;"
        " echo \"--- logcat audio/agm/gsl/acdb/gpr/osal ---\";"
        " grep -iE \"agm|gsl|acdb|gpr|osal|ar_|servreg|pd_mapper|pd-mapper|snd_card|device_init|graph_init|session_obj|aera-audio\" /data/recovery/AERA/logs/logcat-worker.log | grep -v \"type=1400 audit\" | tail -n 60;"
        "} >> %s 2>&1",
        pid, pid, kLogPath);
    (void)system(cmd);
}

static int run_agm_worker(int probe_only) {
    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, on_stop);
    signal(SIGINT, on_stop);
    install_crash_handlers();
    if (!probe_only) prctl(PR_SET_PDEATHSIG, SIGTERM, 0, 0, 0);

    static const char *const agm_paths[] = {
        "/vendor/aera-stock-lib64/libagm.so",
        "/mnt/aera-stock/vendor/lib64/libagm.so",
        "libagm.so",
        NULL
    };
    static const char *const tinyalsa_paths[] = {
        "/vendor/aera-vndk33/libtinyalsa.so",
        "libtinyalsa.so",
        NULL
    };

    void *la = dlopen_first(agm_paths, RTLD_NOW | RTLD_GLOBAL);
    void *lt = dlopen_first(tinyalsa_paths, RTLD_NOW | RTLD_GLOBAL);
    if (!la) {
        log_fmt("worker: could not load libagm.so");
        return 10;
    }

    struct agm_api agm;
    memset(&agm, 0, sizeof(agm));
    agm.init = dlsym(la, "agm_init");
    agm.deinit = dlsym(la, "agm_deinit");
    agm.get_aif_info_list = dlsym(la, "agm_get_aif_info_list");
    agm.aif_set_media_config = dlsym(la, "agm_aif_set_media_config");
    agm.aif_set_metadata = dlsym(la, "agm_aif_set_metadata");
    agm.session_set_metadata = dlsym(la, "agm_session_set_metadata");
    agm.session_aif_set_metadata = dlsym(la, "agm_session_aif_set_metadata");
    agm.session_aif_connect = dlsym(la, "agm_session_aif_connect");
    agm.session_open = dlsym(la, "agm_session_open");
    agm.session_set_config = dlsym(la, "agm_session_set_config");
    agm.session_prepare = dlsym(la, "agm_session_prepare");
    agm.session_start = dlsym(la, "agm_session_start");
    agm.session_write = dlsym(la, "agm_session_write");
    agm.session_stop = dlsym(la, "agm_session_stop");
    agm.session_close = dlsym(la, "agm_session_close");

    if (!agm.init || !agm.get_aif_info_list || !agm.aif_set_media_config ||
        !agm.aif_set_metadata || !agm.session_set_metadata ||
        !agm.session_aif_set_metadata || !agm.session_aif_connect ||
        !agm.session_open || !agm.session_set_config ||
        !agm.session_prepare || !agm.session_start || !agm.session_write) {
        log_fmt("worker: missing required libagm.so symbols");
        return 11;
    }

    struct tinyalsa_api ta;
    memset(&ta, 0, sizeof(ta));
    if (lt) {
        ta.mixer_open = dlsym(lt, "mixer_open");
        ta.mixer_close = dlsym(lt, "mixer_close");
        ta.mixer_get_ctl_by_name = dlsym(lt, "mixer_get_ctl_by_name");
        ta.mixer_ctl_set_enum_by_string = dlsym(lt, "mixer_ctl_set_enum_by_string");
        ta.mixer_ctl_set_value = dlsym(lt, "mixer_ctl_set_value");
    }

    log_fmt("worker: calling agm_init() (probe=%d)...", probe_only);
    int r = agm.init();
    log_fmt("worker: agm_init() -> %d", r);
    if (r != 0) {
        dump_diag_to_log("agm_init failed");
        return 12;
    }

    size_t num_aif = 0;
    r = agm.get_aif_info_list(NULL, &num_aif);
    log_fmt("worker: get_aif_info_list count=%zu r=%d", num_aif, r);
    if (r != 0 || num_aif == 0 || num_aif > 256) return 12;

    struct aif_info *list = calloc(num_aif, sizeof(struct aif_info));
    if (!list) return 12;
    r = agm.get_aif_info_list(list, &num_aif);
    if (r != 0) { free(list); return 12; }

    int spk_aif = -1, hph_aif = -1, proxy_aif = -1;
    for (size_t i = 0; i < num_aif; i++) {
        if (strcmp(list[i].aif_name, kSpeakerBackend) == 0) spk_aif = (int)i;
        else if (strcmp(list[i].aif_name, "CODEC_DMA-LPAIF_RXTX-RX-0") == 0) hph_aif = (int)i;
        else if (strcmp(list[i].aif_name, "PCM_RT_PROXY-RX-1") == 0) proxy_aif = (int)i;
    }
    log_fmt("worker: aif ids: spk=%d hph=%d proxy=%d", spk_aif, hph_aif, proxy_aif);
    free(list);
    if (spk_aif < 0) return 12;

    void *m0 = (ta.mixer_open) ? ta.mixer_open(0) : NULL;
    apply_speaker_path(&ta, m0, 1);

    struct profile {
        const char *name;
        int target;        /* 0=spk, 1=hph (probe), 2=proxy (probe) */
        uint32_t sess_id;  /* unique so libagm NEVER merges metadata across tries */
        uint32_t stream_kv;
        uint32_t dev_kv;
        uint32_t dpp_kv;
        uint32_t channels;
        int use_d2_ckv;
        int use_aif_ckv;
        int dpp_on_sdev;
    };
    static const struct profile profiles[] = {
        { "SPK-LL-DEF-2ch-noD2",    0, 100U, KV_PCM_LL_PLAYBACK, KV_SPEAKER, 0xAC000001U,    2U, 0, 1, 1 },
        { "SPK-LL-MBDRC-2ch-noD2",  0, 101U, KV_PCM_LL_PLAYBACK, KV_SPEAKER, KV_AUDIO_MBDRC, 2U, 0, 1, 1 },
        { "SPK-DB-DEF-2ch-noD2",    0, 102U, KV_PCM_DEEP_BUFFER, KV_SPEAKER, 0xAC000001U,    2U, 0, 1, 1 },
        { "SPK-LL-MBDRC-2ch-D2",    0, 103U, KV_PCM_LL_PLAYBACK, KV_SPEAKER, KV_AUDIO_MBDRC, 2U, 1, 1, 1 },
        { "SPK-DB-MBDRC-2ch-noD2",  0, 104U, KV_PCM_DEEP_BUFFER, KV_SPEAKER, KV_AUDIO_MBDRC, 2U, 0, 1, 1 },
    };

    uint64_t handle = 0;
    uint32_t active_session_id = 0;
    int active_aif_id = -1;
    struct agm_media_config active_mcfg;
    memset(&active_mcfg, 0, sizeof(active_mcfg));

    for (size_t i = 0; i < sizeof(profiles) / sizeof(profiles[0]); i++) {
        const struct profile *pr = &profiles[i];
        if (!probe_only && pr->target != 0) continue;
        int aif_id = (pr->target == 0) ? spk_aif : (pr->target == 1 ? hph_aif : proxy_aif);
        if (aif_id < 0) continue;

        struct agm_media_config mcfg = {
            .rate = kRate,
            .channels = pr->channels,
            .format = AGM_FORMAT_PCM_S16_LE,
            .data_format = AGM_DATA_FORMAT_FIXED_POINT,
        };
        uint8_t smeta[128], ameta[128], sdmeta[128];

        int r_mc = agm.aif_set_media_config((uint32_t)aif_id, &mcfg);

        struct agm_key_value sgkv[2] = {
            { KV_STREAM_RX, pr->stream_kv },
            { KV_INSTANCE,  1U },
        };
        uint32_t ssz = pack_meta(smeta, sgkv, 2, NULL, 0);
        int r_sm = agm.session_set_metadata(pr->sess_id, ssz, smeta);

        struct agm_key_value agkv[2] = {
            { KV_DEVICE_RX,   pr->dev_kv },
            { KV_DEVICEPP_RX, pr->dpp_kv },
        };
        struct agm_key_value ckv[3] = {
            { 0xA5000000U, 48000U },
            { 0xA6000000U, 16U },
            { 0xD2000000U, 0x00800000U },
        };
        uint32_t nckv = pr->use_aif_ckv ? (pr->use_d2_ckv ? 3U : 2U) : 0U;
        uint32_t nagkv = (!pr->dpp_on_sdev && pr->dpp_kv) ? 2U : 1U;
        uint32_t asz = pack_meta(ameta, agkv, nagkv, ckv, nckv);
        int r_am = agm.aif_set_metadata((uint32_t)aif_id, asz, ameta);

        int r_sd = 0;
        if (pr->dpp_on_sdev && pr->dpp_kv) {
            struct agm_key_value sdgkv[2] = {
                { KV_STREAM_RX,   pr->stream_kv },
                { KV_DEVICEPP_RX, pr->dpp_kv },
            };
            uint32_t sdsz = pack_meta(sdmeta, sdgkv, 2, NULL, 0);
            r_sd = agm.session_aif_set_metadata(pr->sess_id, (uint32_t)aif_id, sdsz, sdmeta);
        }

        int r_cn = agm.session_aif_connect(pr->sess_id, (uint32_t)aif_id, true);
        uint64_t h = 0;
        int r_op = (r_cn == 0) ? agm.session_open(pr->sess_id, AGM_SESSION_DEFAULT, &h) : -1;
        log_fmt("worker: try %s (s=%u a=%d): mc=%d sm=%d am=%d sd=%d cn=%d op=%d h=0x%llx",
                pr->name, pr->sess_id, aif_id, r_mc, r_sm, r_am, r_sd, r_cn, r_op, (unsigned long long)h);
        if (r_op == 0 && h != 0) {
            struct agm_session_config scfg;
            memset(&scfg, 0, sizeof(scfg));
            scfg.dir = AGM_DIR_RX;
            scfg.sess_mode = AGM_SESSION_DEFAULT;
            scfg.start_threshold = 0;
            scfg.stop_threshold = 0;
            scfg.data_mode = AGM_DATA_BLOCKING;
            struct agm_buffer_config bcfg = { .count = 4, .size = 4096, .max_metadata_size = 0 };
            int r_sc = agm.session_set_config(h, &scfg, &mcfg, &bcfg);
            int r_pr = (r_sc == 0) ? agm.session_prepare(h) : -1;
            int r_st = (r_pr == 0) ? agm.session_start(h) : -1;
            log_fmt("worker: cfg %s: sc=%d pr=%d st=%d", pr->name, r_sc, r_pr, r_st);
            if (r_st == 0) {
                handle = h;
                active_session_id = pr->sess_id;
                active_aif_id = aif_id;
                active_mcfg = mcfg;
                log_fmt("worker: AGM DIRECT PLAYBACK ACTIVE on %s!", pr->name);
                if (!probe_only || pr->target == 0) break;
                /* If probe hit a non-speaker canary, close & keep logging */
                if (agm.session_stop) agm.session_stop(h);
                if (agm.session_close) agm.session_close(h);
                agm.session_aif_connect(pr->sess_id, (uint32_t)aif_id, false);
                handle = 0;
                continue;
            }
            if (agm.session_close) agm.session_close(h);
        }
        if (r_cn == 0) agm.session_aif_connect(pr->sess_id, (uint32_t)aif_id, false);
    }

    if (!handle) {
        log_fmt("worker: ALL direct libagm profiles failed");
        apply_speaker_path(&ta, m0, 0);
        if (m0 && ta.mixer_close) ta.mixer_close(m0);
        dump_diag_to_log("all profiles failed");
        if (probe_only && agm.deinit) agm.deinit();
        return 13;
    }
    (void)active_mcfg;

    uint8_t buf[4096];
    size_t fill = 0;
    size_t total_bytes = 0;
    int ok = 1;
    if (probe_only) {
        memset(buf, 0, sizeof(buf));
        size_t cnt = sizeof(buf);
        int w = agm.session_write(handle, buf, &cnt);
        log_fmt("worker: PROBE session_write(4096) -> w=%d cnt=%zu", w, cnt);
        ok = (w == 0);
        if (!ok) dump_diag_to_log("probe write failed");
    } else while (!g_stop) {
        ssize_t n = read(STDIN_FILENO, buf + fill, sizeof(buf) - fill);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        fill += (size_t)n;
        if (fill == sizeof(buf)) {
            size_t cnt = fill;
            int w = agm.session_write(handle, buf, &cnt);
            if (w != 0) {
                log_fmt("worker: agm_session_write err=%d after %zu bytes", w, total_bytes);
                ok = 0;
                break;
            }
            total_bytes += fill;
            fill = 0;
        }
    }
    log_fmt("worker: closing session (wrote %zu bytes)", total_bytes);
    if (agm.session_stop) agm.session_stop(handle);
    if (agm.session_close) agm.session_close(handle);
    apply_speaker_path(&ta, m0, 0);
    if (m0 && ta.mixer_close) ta.mixer_close(m0);
    agm.session_aif_connect(active_session_id, (uint32_t)active_aif_id, false);
    if (probe_only && agm.deinit) agm.deinit();
    return ok ? 0 : 14;
}

/* ---------- Parent server process ---------- */
static int start_backend(void) {
    pid_t child = fork();
    if (child < 0) return 0;
    if (child == 0) {
        execl(kBootstrap, "aera-audio-bootstrap", NULL);
        _exit(127);
    }
    int status = 0;
    while (waitpid(child, &status, 0) < 0) {
        if (errno != EINTR) return 0;
    }
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

static pid_t spawn_worker(int *out_fd) {
    int pfd[2];
    if (pipe2(pfd, O_CLOEXEC) != 0) return -1;
    pid_t child = fork();
    if (child < 0) {
        close(pfd[0]);
        close(pfd[1]);
        return -1;
    }
    if (child == 0) {
        close(pfd[1]);
        if (dup2(pfd[0], STDIN_FILENO) < 0) _exit(126);
        close(pfd[0]);
        prctl(PR_SET_PDEATHSIG, SIGTERM, 0, 0, 0);
        setenv("LD_LIBRARY_PATH",
               "/vendor/aera-vndk33:/vendor/aera-audio-abi:/vendor/aera-stock-lib64:"
               "/mnt/aera-stock/vendor/lib64:/vendor/lib64:/system/lib64", 1);
        setenv("LD_PRELOAD", "/vendor/aera-audio-abi/aera-gsl-dynfix.so", 1);
        setenv("ANDROID_ROOT", "/system", 1);
        setenv("ANDROID_DATA", "/data", 1);
        execl(kSelfPath, "aera-audio-bridge", "--agm-worker", NULL);
        _exit(127);
    }
    close(pfd[0]);
    int fl = fcntl(pfd[1], F_GETFL, 0);
    if (fl >= 0) fcntl(pfd[1], F_SETFL, fl | O_NONBLOCK);
    *out_fd = pfd[1];
    return child;
}

static void reap_worker(pid_t child, int write_fd) {
    if (write_fd >= 0) close(write_fd);
    if (child <= 0) return;
    int status = 0;
    for (int i = 0; i < 20; i++) {
        pid_t r = waitpid(child, &status, WNOHANG);
        if (r == child || (r < 0 && errno == ECHILD)) return;
        usleep(20000);
    }
    kill(child, SIGTERM);
    for (int i = 0; i < 15; i++) {
        pid_t r = waitpid(child, &status, WNOHANG);
        if (r == child || (r < 0 && errno == ECHILD)) return;
        usleep(20000);
    }
    kill(child, SIGKILL);
    while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
}

static void drain_silent(int client) {
    uint8_t buf[8192];
    while (!g_stop) {
        ssize_t n = read(client, buf, sizeof(buf));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
    }
}

static void serve_client(int client) {
    struct ucred cred;
    socklen_t clen = sizeof(cred);
    if (getsockopt(client, SOL_SOCKET, SO_PEERCRED, &cred, &clen) != 0 ||
        clen != sizeof(cred) ||
        (cred.uid != kBrowserUid && cred.uid != kMediaUid)) {
        log_fmt("rejected unauthorized local UID");
        return;
    }
    uint32_t hello[4];
    if (!read_all(client, hello, sizeof(hello)) || hello[0] != kMagic ||
        hello[1] != kRate || hello[2] != kChannels || hello[3] != kBits) {
        log_fmt("rejected invalid PCM handshake");
        return;
    }
    if (!g_backend_ok || g_agm_disabled) {
        drain_silent(client);
        return;
    }

    int wfd = -1;
    pid_t worker = spawn_worker(&wfd);
    if (worker < 0) {
        drain_silent(client);
        return;
    }
    log_fmt("spawned direct libagm worker pid=%ld", (long)worker);

    uint8_t buffer[8193];
    size_t carry = 0;
    int last_volume = -1;
    int volume = read_volume();
    int worker_alive = 1;
    int wrote_any = 0;

    while (!g_stop && worker_alive) {
        int pst = 0;
        if (waitpid(worker, &pst, WNOHANG) == worker) {
            int code = WIFEXITED(pst) ? WEXITSTATUS(pst) : -1;
            int sig = WIFSIGNALED(pst) ? WTERMSIG(pst) : 0;
            log_fmt("worker exited code=%d sig=%d (wrote_any=%d)", code, sig, wrote_any);
            if ((code >= 10 && code <= 13 && !wrote_any) || sig != 0) {
                g_agm_disabled = 1;
                log_fmt("disabling worker for session; silent drain keeps video smooth");
            }
            close(wfd); wfd = -1; worker = -1; worker_alive = 0;
            break;
        }
        ssize_t count = read(client, buffer + carry, sizeof(buffer) - carry);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        size_t total = carry + (size_t)count;
        size_t even = total & ~((size_t)1);
        volume = read_volume();
        int32_t gain = kGainQ15[volume];
        if (volume != last_volume) {
            log_fmt("volume=%d%% -> gain_q15=%d", volume, (int)gain);
            last_volume = volume;
        }
        for (size_t off = 0; off < even; off += 2) {
            int32_t s = (int16_t)((uint16_t)buffer[off] | ((uint16_t)buffer[off + 1] << 8));
            s = (s * gain) >> 15;
            buffer[off] = (uint8_t)(int16_t)s;
            buffer[off + 1] = (uint8_t)((uint16_t)(int16_t)s >> 8);
        }
        size_t done = 0;
        int stall_ms = 0;
        while (done < even && !g_stop) {
            ssize_t w = write(wfd, buffer + done, even - done);
            if (w > 0) {
                done += (size_t)w;
                wrote_any = 1;
                stall_ms = 0;
                continue;
            }
            if (w < 0 && errno == EINTR) continue;
            if (w < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
                struct pollfd p = { .fd = wfd, .events = POLLOUT, .revents = 0 };
                int pr = poll(&p, 1, 50);
                stall_ms += 50;
                if (waitpid(worker, &pst, WNOHANG) == worker ||
                    (p.revents & (POLLERR | POLLHUP)) ||
                    (pr == 0 && stall_ms >= 3000)) {
                    log_fmt("worker stalled/died (stall=%dms rev=0x%x), silent drain",
                            stall_ms, p.revents);
                    worker_alive = 0;
                    break;
                }
                continue;
            }
            if (waitpid(worker, &pst, WNOHANG) == worker) {
                log_fmt("pipe EPIPE; worker code=%d sig=%d",
                        WIFEXITED(pst) ? WEXITSTATUS(pst) : -1,
                        WIFSIGNALED(pst) ? WTERMSIG(pst) : 0);
            } else {
                log_fmt("pipe write err=%d, silent drain", errno);
            }
            worker_alive = 0;
            break;
        }
        carry = total - even;
        if (carry) buffer[0] = buffer[even];
    }

    reap_worker(worker, wfd);
    if (!worker_alive && !g_stop) {
        drain_silent(client);
    }
}

int main(int argc, char **argv) {
    if (getuid() != 0) return 64;
    if (argc == 2 && strcmp(argv[1], "--agm-worker") == 0) {
        return run_agm_worker(0);
    }
    if (argc == 2 && strcmp(argv[1], "--agm-probe") == 0) {
        return run_agm_worker(1);
    }
    if (argc != 2 || strcmp(argv[1], "--browser-audio") != 0) {
        fprintf(stderr, "Usage (root recovery only): aera-audio-bridge --browser-audio\n");
        return 64;
    }
    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, on_stop);
    signal(SIGINT, on_stop);
    prctl(PR_SET_PDEATHSIG, SIGTERM, 0, 0, 0);

    int server = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (server < 0) return 70;
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    memcpy(addr.sun_path + 1, kSocketName, sizeof(kSocketName) - 1);
    socklen_t alen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + 1 + sizeof(kSocketName) - 1);
    if (bind(server, (const struct sockaddr *)&addr, alen) != 0 ||
        listen(server, 2) != 0) {
        close(server);
        return 70;
    }
    g_backend_ok = start_backend();
    if (g_backend_ok) {
        log_fmt("browser PCM bridge v4 ready (direct in-process libagm.so)");
    } else {
        log_fmt("AGM sound card unavailable; staying alive in silent-drain mode");
    }
    while (!g_stop) {
        int client = accept4(server, NULL, NULL, SOCK_CLOEXEC);
        if (client < 0) {
            if (errno == EINTR) continue;
            break;
        }
        serve_client(client);
        close(client);
    }
    close(server);
    return 0;
}
