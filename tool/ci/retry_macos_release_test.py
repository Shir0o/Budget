#!/usr/bin/env python3
"""Tests for the macOS release retry."""

import subprocess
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
    def assert_left_alone(self, *args, why, action=retry.STOP):
        decided, job_id, reason = retry.decide(*args)
        self.assertEqual(decided, action)
        self.assertIsNone(job_id)
        self.assertIn(why, reason)

    def test_reruns_only_the_macos_job_that_never_got_a_mac(self):
        action, job_id, _ = retry.decide(release("app-release.aab"), run(), jobs())
        self.assertEqual((action, job_id), (retry.RETRY, 20))

    def test_stops_once_the_mac_build_is_attached(self):
        self.assert_left_alone(
            release("app-release.aab", retry.MACOS_ASSET), run(), jobs(),
            why="already has",
        )

    def test_waits_while_the_release_run_is_going(self):
        for status in ("queued", "in_progress"):
            self.assert_left_alone(
                release(), run(status=status), jobs(None),
                why="still going", action=retry.WAIT,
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
        self.assertEqual(retry.decide(release(), last, jobs())[1], 20)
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


class WatchTest(unittest.TestCase):
    def watch(self, *answers):
        """Runs watch on scripted answers, the last of which repeats."""
        self.now, self.pauses, self.reruns, self.handed_over = 0, [], [], 0
        queue = list(answers)

        def check():
            answer = queue.pop(0) if len(queue) > 1 else queue[0]
            if isinstance(answer, Exception):
                raise answer
            return answer

        def sleep(seconds):
            self.now += seconds
            self.pauses.append(seconds)

        def hand_over():
            self.handed_over += 1

        retry.watch(
            check, self.reruns.append, hand_over,
            clock=lambda: self.now, sleep=sleep, log=lambda _: None,
        )

    def test_retries_until_the_mac_build_is_attached(self):
        self.watch(
            (retry.RETRY, 1, ""), (retry.RETRY, 2, ""),
            (retry.WAIT, None, ""), (retry.STOP, None, ""),
        )
        self.assertEqual(self.reruns, [1, 2])
        self.assertEqual(
            self.pauses, [retry.RETRY_EVERY, retry.RETRY_EVERY, retry.CHECK_EVERY]
        )
        self.assertEqual(self.handed_over, 0)

    def test_does_nothing_when_there_is_nothing_to_retry(self):
        self.watch((retry.STOP, None, ""))
        self.assertEqual((self.reruns, self.pauses, self.handed_over), ([], [], 0))

    def test_hands_over_once_before_github_ends_the_job(self):
        self.watch((retry.RETRY, 1, ""))
        self.assertEqual(self.handed_over, 1)
        self.assertLessEqual(self.now, retry.HAND_OVER_AFTER)

    def test_rides_out_a_short_outage_but_not_a_long_one(self):
        error = subprocess.CalledProcessError(1, "gh")
        self.watch(error, error, (retry.STOP, None, ""))
        self.assertEqual(len(self.pauses), 2)
        with self.assertRaises(subprocess.CalledProcessError):
            self.watch(error)


if __name__ == "__main__":
    unittest.main()
