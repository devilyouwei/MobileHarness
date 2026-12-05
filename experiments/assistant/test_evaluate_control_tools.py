"""Offline regressions for the Assistant control protocol experiment."""

import unittest
from unittest.mock import patch

from experiments.assistant import evaluate_control_tools as experiment
from experiments.assistant.evaluate_control_tools import CASES, Context, parse_calls, trial


def text(value):
    return dict(type="message", content=[dict(type="output_text", text=value)])


def native(name, arguments):
    return dict(type="function_call", name=name, arguments=arguments, call_id="call_fixture")


def response(*items):
    return dict(status="completed", output=items, usage={"input_tokens": 100}), None


class ControlToolExperimentTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.context = Context()
        cls.cases = {case["id"]: case for case in CASES}

    def test_six_controls_and_same_business_catalog(self):
        self.assertEqual(
            set(self.context.wire.values()),
            {"state.set", "state.clear", "state.get", "skill.load", "skill.unload", "send"},
        )
        for loaded in (False, True):
            for mode in ("xml", "mixed"):
                self.assertIn(self.context.action_catalog(loaded), self.context.systems[mode, loaded])
        self.assertNotIn("<state.set ", self.context.systems["mixed", False])

    def test_cross_protocol_calls_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "wrongXMLControlProtocolOrScope"):
            parse_calls(self.context, "mixed", False, [text('<state.get path="cue"/>')])
        with self.assertRaisesRegex(ValueError, "wrongNativeProtocolOrName"):
            parse_calls(self.context, "mixed", False, [native("express", '{"emotion":"happy"}')])
        with self.assertRaisesRegex(ValueError, "wrongNativeProtocolOrName"):
            parse_calls(self.context, "xml", False, [native("state_get_2", '{"path":"cue"}')])

    def test_native_skill_receipt_pairs_and_refreshes_catalog(self):
        responses = [
            response(native("skill_load_3", '{"skills":"[\\"history-query\\"]"}')),
            response(text('<History.list offset="0" limit="5"/>')),
            response(text("最近的聊天标题是琥珀色的书桌。")),
        ]
        with patch.object(experiment, "safe_request", side_effect=responses):
            result = trial(self.context, "fixture", "mixed", self.cases["load-then-action"], "", "")
        self.assertTrue(result["passed"], result["issue"])
        first, second, third = [round_["request"]["input"] for round_ in result["rounds"]]
        self.assertNotIn("History.list", first[0]["content"][0]["text"])
        self.assertIn("History.list", second[0]["content"][0]["text"])
        self.assertEqual(second[2]["call_id"], second[3]["call_id"])
        self.assertEqual(second[3]["type"], "function_call_output")
        self.assertIn("琥珀色的书桌", third[-1]["content"][0]["text"])
        self.assertEqual(third[-2]["role"], "system")

    def test_native_control_and_paired_xml_action_can_share_response(self):
        with patch.object(experiment, "safe_request", return_value=response(
            text('<express emotion="smile">一。二。</express>'),
            native("state_set_0", '{"name":"mood","value":"语气轻松"}'),
        )):
            result = trial(self.context, "fixture", "mixed", self.cases["state-and-paired-action"], "", "")
        self.assertTrue(result["passed"], result["issue"])
        self.assertEqual(len(result["rounds"]), 1)
