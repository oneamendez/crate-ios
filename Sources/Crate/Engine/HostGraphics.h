/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

#pragma once
#include <CrateEngine/crate.h>

/* The released XCFramework predates the lifecycle API. Keep builds that
 * use that pin usable while the engine and framework releases roll out. */
static inline bool CrateHasHostGraphics(void) {
#ifdef CRATE_HAS_HOST_GRAPHICS_LIFECYCLE
    return true;
#else
    return false;
#endif
}

static inline crate_status CrateSetHostForeground(bool foreground) {
#ifdef CRATE_HAS_HOST_GRAPHICS_LIFECYCLE
    return crate_host_set_foreground(foreground, 1000);
#else
    return CRATE_ERR_UNSUPPORTED;
#endif
}
