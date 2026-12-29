#!/usr/bin/env python3
"""Re-runs the newest release's macOS job when GitHub had no Mac to run it.

GitHub cancels a job that waits 15 minutes for a hosted runner, which leaves a
release without its Mac files. `.github/workflows/retry-macos-release.yml` runs
this after each release. It re-runs only that one job every half hour, so
nothing is sent to Google Play again, and it leaves a build that ran and failed
for a person to look at.
"""

import json
import os
import subprocess
import sys
import time

MACOS_JOB = "Build and attach the macOS release"
MACOS_ASSET = "budget-macos.zip"
# GitHub allows 50 re-runs of one run. Stopping at 40 attempts gives about 20
# hours of tries and leaves room for re-runs by hand.
MAX_ATTEMPTS = 40

RETRY, WAIT, STOP = "retry", "wait", "stop"
MINUTE = 60
RETRY_EVERY = 30 * MINUTE
CHECK_EVERY = 5 * MINUTE
# GitHub ends a job after 6 hours, so a fresh run takes over before that.
HAND_OVER_AFTER = 5 * 60 * MINUTE
MAX_API_FAILURES = 5


def decide(release, run, jobs):
    """Returns (RETRY, WAIT or STOP, id of the job to re-run or None, why)."""
    tag = release["tag_name"]
    if any(asset["name"] == MACOS_ASSET for asset in release["assets"]):
        return STOP, None, f"{tag} already has its Mac build."
    if run is None:
        return STOP, None, f"{tag} has no Release run."
    if run["status"] != "completed":
        return WAIT, None, f"The Release run for {tag} is still going."
    job = next((j for j in jobs if j["name"] == MACOS_JOB), None)
    if job is None:
        return STOP, None, f"The Release run for {tag} has no macOS job."
    # A job that never got a runner is cancelled with no steps. Anything else
    # started, so running it again would only repeat the failure.
    if job["conclusion"] != "cancelled" or job["steps"]:
        return STOP, None, (
            f"The macOS job for {tag} ended as {job['conclusion']} after it "
            "got a Mac, so it needs a look instead of a retry."
        )
    attempt = run["run_attempt"]
    if attempt >= MAX_ATTEMPTS:
        return STOP, None, (
            f"The macOS job for {tag} never got a Mac in {attempt} attempts, "
            "so the automatic retries have stopped."
        )
    return (
        RETRY,
        job["id"],
        f"Trying the macOS job for {tag} again, attempt {attempt + 1}.",
    )


def gh_api(path, *args):
    result = subprocess.run(
        ["gh", "api", path, *args], check=True, stdout=subprocess.PIPE, text=True
    )
    return json.loads(result.stdout) if result.stdout.strip() else None


def check(repo):
    release = gh_api(f"{repo}/releases/latest")
    runs = gh_api(
        f"{repo}/actions/workflows/release.yml/runs"
        f"?branch={release['tag_name']}&event=push&per_page=1"
    )["workflow_runs"]
    if not runs:
        return decide(release, None, [])
    run = runs[0]
    jobs = gh_api(f"{repo}/actions/runs/{run['id']}/jobs?filter=latest&per_page=100")
    return decide(release, run, jobs["jobs"])


def watch(check, rerun, hand_over, clock=time.monotonic, sleep=time.sleep, log=print):
    """Retries until there is nothing left to do or it is time to hand over."""
    started = clock()
    failures = 0
    while True:
        try:
            action, job_id, reason = check()
            log(reason)
            if action == RETRY:
                rerun(job_id)
            failures = 0
        except subprocess.CalledProcessError as error:
            failures += 1
            if failures == MAX_API_FAILURES:
                raise
            action = WAIT
            log(f"GitHub didn't answer ({error}). Trying again soon.")
        if action == STOP:
            return
        pause = RETRY_EVERY if action == RETRY else CHECK_EVERY
        if clock() - started + pause > HAND_OVER_AFTER:
            log("Handing over to a fresh run.")
            hand_over()
            return
        sleep(pause)


def log(message):
    line = f"{time.strftime('%H:%M')} UTC: {message}"
    print(line, flush=True)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as file:
            file.write(f"- {line}\n")


def main():
    repo = f"repos/{os.environ['GITHUB_REPOSITORY']}"
    if "--dry-run" in sys.argv[1:]:
        print(check(repo))
        return
    watch(
        check=lambda: check(repo),
        rerun=lambda job_id: gh_api(
            f"{repo}/actions/jobs/{job_id}/rerun", "-X", "POST"
        ),
        hand_over=lambda: gh_api(
            f"{repo}/actions/workflows/retry-macos-release.yml/dispatches",
            "-X",
            "POST",
            "-f",
            f"ref={os.environ['GITHUB_REF_NAME']}",
        ),
        log=log,
    )


if __name__ == "__main__":
    main()
