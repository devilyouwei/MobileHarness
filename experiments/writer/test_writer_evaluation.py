"""Offline regression for the Writer runner's configured matrix entry point."""
import json
from pathlib import Path
import unittest

ROOT = next(p for p in Path(__file__).resolve().parents if (p / "experiments").is_dir())


class WriterEvaluationConfigurationTests(unittest.TestCase):
    def test_matrix_configuration_resolves_a_task_owned_case_set(self):
        configuration = json.loads((ROOT / "experiments/writer/writer-evaluation.json").read_text())
        path = (ROOT / configuration["scenarioFile"]).resolve()
        self.assertEqual(path.parent, ROOT / "experiments/writer/datasets")
        matrix = json.loads(path.read_text())
        self.assertTrue(matrix["cases"])
        self.assertEqual(len(matrix["cases"]), len({item["id"] for item in matrix["cases"]}))

    def test_repair_comparison_seed_keeps_consumer_and_requires_click(self):
        data = json.loads((ROOT / "experiments/writer/datasets/writer-workflows.json").read_text())
        case = next(row for row in data["cases"] if row["id"] == "R01-start-button-repair")
        self.assertTrue(case["counter"])
        self.assertIn("game.js", case["unchangedFiles"])
        self.assertIn("运行中", case["domContains"])


class BubbleRepairBehaviorTests(unittest.IsolatedAsyncioTestCase):
    async def test_gameplay_positive_and_negative_controls(self):
        import evaluate_bubble_repairs as repairs
        try:
            from playwright.async_api import async_playwright
        except ImportError:
            self.skipTest('Playwright is required for browser scoring controls')
        data = json.loads(repairs.DATA.read_text())
        files = {'index.html': data['html'], 'game.js': data['js'], 'style.css': data['css']}
        self.assertTrue((await repairs.gameplay(files, 'layout'))['passed'])
        broken = dict(files)
        for before, after in data['cases'][1]['substitutions']:
            broken['game.js'] = broken['game.js'].replace(before, after)
        self.assertFalse((await repairs.gameplay(broken, 'layout'))['passed'])
        self.assertFalse((await repairs.gameplay(files, 'difficulty'))['passed'])
        files['game.js'] = files['game.js'].replace('speed = 2;', 'speed = 2 + elapsed / 100;').replace(
            'interval = 20;', 'interval = Math.max(3, 20 - Math.floor(elapsed / 40));').replace(
            'missed++;', 'if (++missed > 10) { active = false; statusText.textContent = "游戏结束"; }')
        self.assertTrue((await repairs.gameplay(files, 'difficulty'))['passed'])
