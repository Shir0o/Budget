#!/usr/bin/env python3
"""Tests for the no-real-data CI check."""

import unittest

import no_real_data

# Fixture numbers are built by concatenation so this tracked file never
# contains a contiguous card-like literal if the check's rules change.
CARD = "4111" + "1111" + "1111" + "1111"
ROUTING = "1234" + "56780"


class NoRealDataTest(unittest.TestCase):
    def test_flags_luhn_valid_card_in_plain_and_grouped_forms(self):
        for text in (CARD, "4111" + " 1111" + " 1111" + " 1111", "4111" + "-1111" + "-1111" + "-1111"):
            issues = no_real_data.find_issues(text, set())
            self.assertEqual(len(issues), 1, text)
            self.assertIn("card-like", issues[0])

    def test_ignores_non_luhn_digit_run(self):
        self.assertEqual(no_real_data.find_issues("1234" + "5678" + "9012", set()), [])

    def test_flags_aba_routing_number_plain_and_grouped(self):
        for text in (ROUTING, "1234" + " 56780", "123" + " 456 780"):
            issues = no_real_data.find_issues(f"routing {text}", set())
            self.assertEqual(len(issues), 1, text)
            self.assertIn("ABA", issues[0])
            self.assertNotIn(ROUTING, issues[0])

    def test_flags_card_after_grouped_order_id(self):
        text = "1234" + " 5678 " + CARD
        issues = no_real_data.find_issues(text, set())
        self.assertEqual(issues, [f"card-like number ending in {CARD[-4:]}"])
        self.assertNotIn(CARD, issues[0])

    def test_flags_credentialed_simplefin_url(self):
        url = "https://user:pass@" + "beta-bridge.simplefin.org/access/xyz"
        issues = no_real_data.find_issues(url, set())
        self.assertEqual(len(issues), 1)
        self.assertIn("SimpleFIN", issues[0])
        self.assertNotIn("user:pass", issues[0])
        self.assertIn("https://beta-bridge.simplefin.org", issues[0])

    def test_allows_plain_simplefin_url_without_credentials(self):
        url = "https://beta-bridge.simplefin.org/"
        self.assertEqual(no_real_data.find_issues(url, set()), [])

    def test_ignores_alphanumeric_hex_ids(self):
        self.assertEqual(no_real_data.find_issues("e6c9526114522100a895f8766b13e472ad494f0e", set()), [])

    def test_allowlisted_value_passes(self):
        self.assertEqual(no_real_data.find_issues(CARD, {CARD}), [])

    def test_allowlist_covers_synthetic_order_id_slices(self):
        allowlist = no_real_data.load_allowlist()
        text = "01937123-4567-7890-8123-456789012345"
        self.assertEqual(no_real_data.find_issues(text, allowlist), [])


if __name__ == "__main__":
    unittest.main()
