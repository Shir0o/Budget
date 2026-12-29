#!/usr/bin/env python3
"""Tests for the macOS release retry."""

import unittest

import retry_macos_release as retry


def release(*assets):
    return {"tag_name": "v1.2.3", "assets": [{"name": name} for name in assets]}


def run(status="completed", attempt=1):
    return {"id": 1, "status": status, "run_attempt": attempt}


def jobs(conclusion="cancelled", steps=()):
    return [
        {"id": 10, "name": "Build and publish to Play internal testing",
         "conclusion": "success", "steps": [{}]},
        {"id": 20, "name": retry.MACOS_JOB,
         "conclusion": conclusion, "steps": list(steps)},
    ]


class DecideTest(unittest.TestCase):
    def assert_left_alone(self, *args, why):
        job_id, reason = retry.decide(*args)
        self.assertIsNone(job_id)
        self.assertIn(why, reason)

    def test_reruns_only_the_macos_job_that_never_got_a_mac(self):
        job_id, _ = retry.decide(release("app-release.aab"), run(), jobs())
        self.assertEqual(job_id, 20)

    def test_stops_once_the_mac_build_is_attached(self):
        self.assert_left_alone(
            release("app-release.aab", retry.MACOS_ASSET), run(), jobs(),
            why="already has",
        )

    def test_waits_while_the_release_run_is_going(self):
        for status in ("queued", "in_progress"):
            self.assert_left_alone(
                release(), run(status=status), jobs(None), why="still going"
            )

    def test_leaves_a_build_that_started_and_did_not_finish(self):
        self.assert_left_alone(
            release(), run(), jobs("failure", [{}]), why="needs a look"
        )
        self.assert_left_alone(
            release(), run(), jobs("cancelled", [{}]), why="needs a look"
        )

    def test_stops_at_the_limit(self):
        last = run(attempt=retry.MAX_ATTEMPTS - 1)
        self.assertEqual(retry.decide(release(), last, jobs())[0], 20)
        self.assert_left_alone(
            release(), run(attempt=retry.MAX_ATTEMPTS), jobs(), why="have stopped"
        )

    def test_leaves_a_release_with_no_run_or_no_macos_job(self):
        self.assert_left_alone(release(), None, [], why="no Release run")
        self.assert_left_alone(release(), run(), jobs()[:1], why="no macOS job")

    def test_job_name_matches_the_release_workflow(self):
        with open(".github/workflows/release.yml", encoding="utf-8") as file:
            workflow = file.read()
        self.assertIn(f"name: {retry.MACOS_JOB}\n", workflow)
        self.assertIn(retry.MACOS_ASSET, workflow)


if __name__ == "__main__":
    unittest.main()
