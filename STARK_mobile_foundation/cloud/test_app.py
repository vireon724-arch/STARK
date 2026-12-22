import unittest

from pydantic import ValidationError

from app import ChatRequest, SlidingWindowLimiter


class GatewayValidationTests(unittest.TestCase):
    def test_rejects_client_extra_fields(self):
        with self.assertRaises(ValidationError):
            ChatRequest.model_validate({
                "messages": [{"role": "user", "content": "hello"}],
                "tools": [{"type": "computer"}],
            })

    def test_requires_user_final_message(self):
        with self.assertRaises(ValidationError):
            ChatRequest.model_validate({
                "messages": [
                    {"role": "user", "content": "hello"},
                    {"role": "assistant", "content": "hi"},
                ]
            })

    def test_rejects_blank_message(self):
        with self.assertRaises(ValidationError):
            ChatRequest.model_validate({"messages": [{"role": "user", "content": "  "}]})

    def test_limits_message_count(self):
        with self.assertRaises(ValidationError):
            ChatRequest.model_validate({
                "messages": [{"role": "user", "content": "x"} for _ in range(13)]
            })

    def test_limits_aggregate_content(self):
        with self.assertRaises(ValidationError):
            ChatRequest.model_validate({
                "messages": [{"role": "user", "content": "x" * 6000} for _ in range(5)]
            })

    def test_sliding_window_limiter(self):
        limiter = SlidingWindowLimiter()
        self.assertTrue(limiter.allow("user", 2, now=100.0))
        self.assertTrue(limiter.allow("user", 2, now=101.0))
        self.assertFalse(limiter.allow("user", 2, now=102.0))
        self.assertTrue(limiter.allow("user", 2, now=161.0))


if __name__ == "__main__":
    unittest.main()
