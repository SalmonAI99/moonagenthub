from unittest import TestCase
from intervals import merge_intervals


class TestIntervals(TestCase):
    def test_nested(self):
        self.assertEqual(merge_intervals([(1, 9), (3, 4)]), [(1, 9)])

    def test_touching(self):
        self.assertEqual(merge_intervals([(2, 4), (4, 7)]), [(2, 7)])

    def test_no_mutation(self):
        values = [(4, 5), (1, 2)]
        self.assertEqual(merge_intervals(values), [(1, 2), (4, 5)])
        self.assertEqual(values, [(4, 5), (1, 2)])
