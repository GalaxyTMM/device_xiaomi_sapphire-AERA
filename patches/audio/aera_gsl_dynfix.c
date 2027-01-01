/*
 * SPDX-License-Identifier: Apache-2.0
 * Bypass optional AMDB dynamic codec registration during gsl_init() on sapphire
 * recovery (where opcode 0x0100101E returns AR_EBADPARAM=2 for non-PCM modules).
 *
 * Only overrides the two PLT-resolved GSL dynamic-module-manager entrypoints
 * so agm_init() succeeds and static ADSP PCM/DMA/CODEC/RDAC graphs run normally.
 */
#include <stdint.h>

__attribute__((visibility("default")))
int32_t gsl_do_load_bootup_dyn_modules(uint32_t master_proc, uint32_t handle) {
    (void)master_proc;
    (void)handle;
    return 0;
}

__attribute__((visibility("default")))
int32_t gsl_do_unload_bootup_dyn_modules(uint32_t master_proc, uint32_t handle) {
    (void)master_proc;
    (void)handle;
    return 0;
}
