#!/usr/bin/env python3
"""Compare a rendered bcftools config.h with one of upstream configure's reference headers.

    python3 config_diff.py <rendered config.h> <reference config.h> [--arm NAME ...]

This is samtools' config_diff.py: htslib's comparer
(../htslib/config_diff.py in this probe), loaded and reused as it
stands, with bcftools' own lists (plan D7):

  * HAVE_LIBZ, in config.h.in and read by no source or system header
    (configure defines it only as a side effect of AC_CHECK_LIB), must stay
    undefined in the rendering, whatever the reference says. It is bcftools'
    one such name; the PACKAGE_* names are compared, as package_info renders
    them.
  * The arms below change what the reference is taken to say, for a rendering
    made with the bcftools-plugins flag set the other way from the reference.

Every other macro either file mentions is compared: defined or not, and the
value, with runs of whitespace folded. The one reference this probe carries,
beside this file, is the header upstream's configure wrote for MinGW-w64:

  config.h.mingw-x86_64-default          ./configure --host=x86_64-w64-mingw32, plugins on
                                         (no --arm)

Exit 0 when the two agree, 1 when they don't (each difference is named), 2 on a
usage or parse error.
"""
import importlib.util
import os
import sys

HTSLIB_CONFIG_DIFF = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "htslib", "config_diff.py")
_spec = importlib.util.spec_from_file_location("htslib_config_diff", HTSLIB_CONFIG_DIFF)
c = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(c)

# Plan D7, measured over the 1.25 tarball: config.h.in has 14 #undefs; HAVE_LIBZ
# is the only one that no source and no system header reads.
EXPECTED_UNDEFINED = frozenset({"HAVE_LIBZ"})

# An arm maps macro -> value the rendering must have (None = undefined).
ARMS = {
    # a bcftools-plugins=false rendering against a plugins-on reference
    "plugins-off": {"ENABLE_BCF_PLUGINS": None, "PLUGIN_EXT": None},
    # a bcftools-plugins=true rendering against a plugins-off reference
    "plugins-on": {"ENABLE_BCF_PLUGINS": "1", "PLUGIN_EXT": '".so"'},
    "plugins-on-mingw": {"ENABLE_BCF_PLUGINS": "1", "PLUGIN_EXT": '".dll"'},
}

c.EXPECTED_UNDEFINED = EXPECTED_UNDEFINED
c.ARMS = ARMS
c.__doc__ = __doc__

if __name__ == "__main__":
    sys.exit(c.main())
