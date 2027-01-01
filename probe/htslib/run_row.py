"""One row: the presubmit's jobs for one platform and one Bazel, then checks that they tested htslib.

  run_row.py --ci CI_SCRIPTS --work DIR --platform macos --bazel 8.0.0 [--overwrite 10.0.0rc4]

Run from the registry checkout under test. The jobs (the main tests, and the test module where the
presubmit has one for the platform) are picked by platform and Bazel from htslib's presubmit.yml, as
the registry's scripts expand it. --overwrite is the scripts' own --overwrite_bazel_version, for a
Bazel that the presubmit doesn't list.

A job can end green without having tested anything, so each one also has to show:
- the Bazel it ran, by its build label;
- every flag of its task on the command lines of Bazel's build and test;
- where the task has --sandbox_block_path, a sandbox that heeds it (darwin-sandbox on a Mac);
- all of its tests executed and passed in this run: none skipped, filtered or from a cache;
- for the main tests, upstream's own counts of cases in every script test (script-counts.sh), and
  test_hfile_libcurl, which used to time out on Macs, passing at the first try.
"""

import argparse
import os
import pathlib
import re
import shlex
import subprocess
import sys

MODULE, VERSION = "htslib", "1.25"
# 22 C and smoke tests, 14 of upstream's script tests, and one on htslib as a shared library; the test
# module's own 10.
TESTS = {"main tests": 37, "test module": 10}
RUNNERS = {"main tests": "anonymous_module_runner", "test module": "test_module_runner"}
HERE = pathlib.Path(__file__).resolve().parent
# Colours, and the time that --show_timestamps puts before a message.
NOISE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|^\(\d\d:\d\d:\d\d\) ")


def summary(line):
    print(line, flush=True)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write(line + "\n")


def pick(config, platform, bazel):
    """The one task of an expanded config for this platform and Bazel with no build setting of its own."""
    found = {
        name: task
        for name, task in config.get("tasks", {}).items()
        if task.get("platform") == platform
        and task.get("bazel") == bazel
        and not any(f.startswith("--@") for f in task.get("build_flags", []))
    }
    if len(found) > 1:
        sys.exit(f"::error::more than one task for {platform} on {bazel}: {sorted(found)}")
    return next(iter(found.items()), (None, None))


def run(kind, name, args):
    """Runs one job through the registry's scripts, and returns its exit code and its output."""
    work = args.work / kind.replace(" ", "-")
    work.mkdir(parents=True)
    command = [sys.executable, str(HERE / "registry_ci.py"), str(args.ci), str(work), RUNNERS[kind]]
    command += [f"--module_name={MODULE}", f"--module_version={VERSION}", f"--task={name}"]
    if args.overwrite:
        command.append(f"--overwrite_bazel_version={args.overwrite}")
    env = dict(
        os.environ,
        BAZELCI_LOCAL_RUN="1",
        # Set for the registry's presubmit: Bazel 8.x and rolling also get its incompatible flags.
        ENABLE_BAZELISK_MIGRATE="1",
        BUILDKITE_ORGANIZATION_SLUG="bazel",
        BUILDKITE_COMMIT=subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
    )
    # Upstream's mock HTTP server prints its port in two pieces when Python's output is unbuffered.
    env.pop("PYTHONUNBUFFERED", None)
    print(shlex.join(command), flush=True)
    lines = []
    with subprocess.Popen(
        command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace"
    ) as process:
        for line in process.stdout:
            sys.stdout.write(line)
            sys.stdout.flush()
            lines.append(NOISE.sub("", NOISE.sub("", line)).rstrip("\r\n"))
    return process.returncode, lines, work


def check(kind, task, code, lines, work, args):
    """What is wrong with a job's run, as a list; empty if it tested what it should."""
    wrong = [] if code == 0 else [f"the registry's script ended with exit code {code}"]

    label = next((m.group(1) for l in lines if (m := re.fullmatch(r"Build label: (\S+)", l))), None)
    wanted = task["bazel"]
    if not label or not (label == wanted or wanted.endswith(".x") and label.startswith(wanted[:-1])):
        wrong.append(f"ran Bazel {label}, not {wanted}")

    for action, needed in (("build", bool(task.get("build_targets"))), ("test", True)):
        # The scripts print each command line before they run it.
        ran = [l.split() for l in lines if re.match(rf"bazel (--\S+ )*{action} --", l)]
        if needed and not ran:
            wrong.append(f"no bazel {action} was run")
        for flag in task.get(f"{action}_flags", []):
            if needed and not all(flag in words for words in ran):
                wrong.append(f"bazel {action} ran without the task's {flag}")

    strategies = [l for l in lines if re.match(r"INFO: \d+ process(es)?: ", l)]
    blocks = any(f.startswith("--sandbox_block_path") for f in task.get("test_flags", []))
    if blocks and not any(re.search(r" (darwin|linux)-sandbox", l) for l in strategies):
        wrong.append(f"no sandbox that heeds --sandbox_block_path: {strategies}")

    tests = TESTS[kind]
    executed = ([l for l in lines if re.match(r"Executed \d+ out of ", l)] or ["no test summary"])[-1]
    if executed != f"Executed {tests} out of {tests} tests: {tests} tests pass.":
        wrong.append(f'expected {tests} tests to run and pass, got "{executed}"')

    summary(f"- {kind.capitalize()}: Bazel {label}, flags `{' '.join(task.get('test_flags', [])) or 'none'}`. {executed}")
    for l in strategies[-2:]:
        summary(f"  - {l}")
    for l in lines:
        # The registry allows three attempts; a test that needed more than one still counts as passed.
        if re.match(r"//\S+|@\S+", l) and re.search(r"\s(FLAKY|FAILED|TIMEOUT|NO STATUS)\b", l):
            summary(f"  - {' '.join(l.split())}")
            if "FLAKY" in l:
                print(f"::warning::{' '.join(l.split())}")

    if kind == "main tests":
        # Once for each of the scripts' runs: on 8.x there is a second, with the incompatible flags.
        libcurl = [" ".join(l.split()[1:]) for l in lines if re.match(r"@htslib//test:test_hfile_libcurl\s", l)]
        summary(f"  - **test_hfile_libcurl: {', then '.join(libcurl) or 'no result'}**")
        if not libcurl or not all(re.fullmatch(r"PASSED in [\d.]+s", l) for l in libcurl):
            wrong.append(f"test_hfile_libcurl didn't pass at the first try: {libcurl}")
        flags = work / "bazel-bin" / "external" / f"{MODULE}+" / "linkopts.flags"
        if flags.is_file():
            summary(f"  - Libraries that the probes found for htslib to link: {flags.read_text().split() or 'none'}")
        else:
            wrong.append("no linkopts.flags, which htslib's link options name")
        logs = work / "bazel-testlogs" / "external" / f"{MODULE}+"
        counts = subprocess.run(
            ["bash", str(HERE / "script-counts.sh"), str(logs), "defaults"], stdout=subprocess.PIPE, text=True
        )
        for l in counts.stdout.splitlines():
            summary(f"  - {l}")
        if counts.returncode:
            wrong.append("upstream's script tests didn't run the cases they should")
    return wrong


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ci", type=lambda p: pathlib.Path(p).resolve(), required=True)
    parser.add_argument("--work", type=lambda p: pathlib.Path(p).resolve(), required=True)
    parser.add_argument("--platform", required=True)
    parser.add_argument("--bazel", required=True)
    parser.add_argument("--overwrite")
    args = parser.parse_args()

    sys.path[:0] = [str(args.ci), str(args.ci / "bazel-central-registry")]
    import bcr_presubmit

    bazel = args.overwrite or args.bazel
    configs = {
        "main tests": bcr_presubmit.get_anonymous_module_task_config(MODULE, VERSION, args.overwrite),
        "test module": bcr_presubmit.get_test_module_task_config(MODULE, VERSION, args.overwrite),
    }
    wrong = []
    for kind, config in configs.items():
        name, task = pick(config, args.platform, bazel)
        if not task:
            summary(f"- {kind.capitalize()}: the presubmit has none for {args.platform} on {bazel}")
            if kind == "main tests":
                wrong.append("the presubmit has no main tests for this row")
            continue
        print(f"::group::{kind}: {name} {task}", flush=True)
        result = run(kind, name, args)
        print("::endgroup::", flush=True)
        wrong += [f"{kind}: {w}" for w in check(kind, task, *result, args)]
    for w in wrong:
        print(f"::error::{w}")
        summary(f"- **Wrong:** {w}")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
