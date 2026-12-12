import unittest
from crawler import extract_isbn, is_valid_isbn


class IsbnTests(unittest.TestCase):
    def test_valid_isbn_13(self):
        self.assertTrue(is_valid_isbn("9780306406157"))

    def test_valid_isbn_10(self):
        self.assertTrue(is_valid_isbn("0306406152"))

    def test_invalid_isbn(self):
        self.assertFalse(is_valid_isbn("9780306406158"))

    def test_attribute_is_preferred(self):
        product = {
            "attributes": [{"name": "ISBN", "terms": [{"name": "978-0-306-40615-7"}]}],
            "description": "Another edition ISBN 0306406152",
        }
        self.assertEqual(extract_isbn(product), "9780306406157")

    def test_description_fallback(self):
        product = {"description": "ISBN: 978-0-306-40615-7"}
        self.assertEqual(extract_isbn(product), "9780306406157")

    def test_missing_isbn(self):
        self.assertIsNone(extract_isbn({"name": "A Bengali story", "sku": "1234567890"}))


if __name__ == "__main__":
    unittest.main()
