#!/usr/bin/env python3
"""Re-runs the newest release's macOS job when GitHub had no Mac to run it.

GitHub cancels a job that waits 15 minutes for a hosted runner, which leaves a
release without its Mac files. `.github/workflows/retry-macos-release.yml` runs
this every hour. It re-runs only that one job, so nothing is sent to Google
Play again, and it leaves a build that ran and failed for a person to look at.
"""

import json
import os
import subprocess
import sys

MACOS_JOB = "Build and attach the macOS release"
MACOS_ASSET = "budget-macos.zip"
# GitHub allows 50 re-runs of one run. Stopping at 40 attempts gives about a day
# and a half of hourly tries and leaves room for re-runs by hand.
MAX_ATTEMPTS = 40


def decide(release, run, jobs):
    """Returns (id of the job to re-run or None, why)."""
    tag = release["tag_name"]
    if any(asset["name"] == MACOS_ASSET for asset in release["assets"]):
        return None, f"{tag} already has its Mac build."
    if run is None:
        return None, f"{tag} has no Release run."
    if run["status"] != "completed":
        return None, f"The Release run for {tag} is still going."
    job = next((j for j in jobs if j["name"] == MACOS_JOB), None)
    if job is None:
        return None, f"The Release run for {tag} has no macOS job."
    # A job that never got a runner is cancelled with no steps. Anything else
    # started, so running it again would only repeat the failure.
    if job["conclusion"] != "cancelled" or job["steps"]:
        return None, (
            f"The macOS job for {tag} ended as {job['conclusion']} after it "
            "got a Mac, so it needs a look instead of a retry."
        )
    attempt = run["run_attempt"]
    if attempt >= MAX_ATTEMPTS:
        return None, (
            f"The macOS job for {tag} never got a Mac in {attempt} attempts, "
            "so the automatic retries have stopped."
        )
    return job["id"], f"Trying the macOS job for {tag} again, attempt {attempt + 1}."


def gh_api(path, *args):
    result = subprocess.run(
        ["gh", "api", path, *args], check=True, stdout=subprocess.PIPE, text=True
    )
    return json.loads(result.stdout) if result.stdout.strip() else None


def main():
    repo = f"repos/{os.environ['GITHUB_REPOSITORY']}"
    release = gh_api(f"{repo}/releases/latest")
    tag = release["tag_name"]
    runs = gh_api(
        f"{repo}/actions/workflows/release.yml/runs"
        f"?branch={tag}&event=push&per_page=1"
    )["workflow_runs"]
    run = runs[0] if runs else None
    jobs = []
    if run is not None:
        jobs = gh_api(f"{repo}/actions/runs/{run['id']}/jobs?filter=latest&per_page=100")[
            "jobs"
        ]
    job_id, reason = decide(release, run, jobs)
    print(reason)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as file:
            file.write(f"{reason}\n")
    if job_id is not None and "--dry-run" not in sys.argv[1:]:
        gh_api(f"{repo}/actions/jobs/{job_id}/rerun", "-X", "POST")


if __name__ == "__main__":
    main()
