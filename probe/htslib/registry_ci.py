"""Runs the registry's own bcr_presubmit.py, as its Buildkite jobs do, on a machine that isn't theirs.

  registry_ci.py CI_SCRIPTS WORK_DIR <bcr_presubmit.py's own arguments>

The working directory is the registry checkout under test, as in the registry's jobs. CI_SCRIPTS is
bazelbuild/continuous-integration's buildkite folder at a pinned commit. The scripts read the module's
presubmit.yml, expand its matrix, write the module that depends on htslib (or lay out the test module
from htslib's vendored source), and run Bazel. BAZELCI_LOCAL_RUN, their own switch, leaves out the
remote cache and the uploads. Three things are replaced, each tied to the registry's machines:
"""

import os
import pathlib
import sys

scripts, work = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]).resolve()
sys.path[:0] = [str(scripts), str(scripts / "bazel-central-registry")]

import bazelci  # noqa: E402
import bcr_presubmit  # noqa: E402

# 1. Their checkouts live under /Users/buildkite or /var/lib/buildkite-agent.
bazelci.get_repositories_root = lambda: str(work)

# 2. They switch to the last Xcode in name order, with sudo. Here the image's default stays: GitHub's
#    images also hold betas, which can sort last.
bazelci.activate_xcode = lambda task_config: bazelci.eprint("Keeping the image's default Xcode")

# 3. On macOS they start Bazel with java.net.preferIPv6Addresses. GitHub's runners have no IPv6.
if bazelci.is_mac():
    bazelci.common_startup_flags = lambda: []

sys.exit(bcr_presubmit.main(sys.argv[3:]))
