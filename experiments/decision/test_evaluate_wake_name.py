import unittest


class WakeNameScoringTests(unittest.TestCase):
    def test_complete_template_is_required_and_can_begin_mid_stream(self):
        import numpy as np
        from .evaluate_wake_name import scores

        template = np.eye(6)
        stream = np.vstack([np.zeros((4, 6)), template, np.zeros((4, 6))])
        trace = scores(template, stream)
        self.assertTrue(np.isneginf(trace[0]))
        self.assertLess(max(trace[:7]), 1)
        self.assertEqual(trace[9], 1)

    def test_unrelated_frames_do_not_activate(self):
        import numpy as np
        from .evaluate_wake_name import scores

        template = np.tile([1., 0.], (6, 1))
        unrelated = np.tile([0., 1.], (20, 1))
        self.assertEqual(max(scores(template, unrelated)), 0)
