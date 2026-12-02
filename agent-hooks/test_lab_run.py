#!/usr/bin/env python3
"""The Model Lab's runner, where it decides things without MLX: the design of a blank
model, and what it reads."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("lab_run", HERE / "lab_run.py")
lab = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lab)

QWEN = {
    "model_type": "qwen2", "hidden_size": 896, "num_hidden_layers": 24, "num_attention_heads": 14,
    "num_key_value_heads": 2, "intermediate_size": 4864, "vocab_size": 151936, "tie_word_embeddings": True,
    "quantization": {"bits": 4, "group_size": 64}, "torch_dtype": "bfloat16",
}


class BlankDesign(unittest.TestCase):
    def test_its_own_size_keeps_the_design_and_drops_the_packing(self):
        config = lab.blank_config(QWEN, 0, 0, 0)
        self.assertNotIn("quantization", config)
        self.assertNotIn("torch_dtype", config)
        self.assertEqual((config["hidden_size"], config["num_hidden_layers"], config["num_attention_heads"]), (896, 24, 14))
        # The one it was read from isn't changed.
        self.assertIn("quantization", QWEN)

    def test_a_smaller_one_keeps_its_proportions(self):
        config = lab.blank_config(QWEN, 128, 4, 4)
        self.assertEqual((config["hidden_size"], config["num_hidden_layers"], config["num_attention_heads"]), (128, 4, 4))
        self.assertEqual(config["intermediate_size"], 688)
        self.assertEqual(config["num_key_value_heads"], 2)
        self.assertEqual(config["vocab_size"], 151936)

    def test_shared_heads_always_divide_the_heads(self):
        wide = dict(QWEN, num_attention_heads=32, num_key_value_heads=8)
        self.assertEqual(lab.blank_config(wide, 256, 6, 8)["num_key_value_heads"], 8)
        self.assertEqual(lab.blank_config(wide, 252, 6, 6)["num_key_value_heads"], 6)
        self.assertEqual(lab.blank_config(dict(wide, num_key_value_heads=4), 252, 6, 6)["num_key_value_heads"], 3)

    def test_a_head_size_that_is_written_down_follows(self):
        self.assertEqual(lab.blank_config(dict(QWEN, head_dim=64), 256, 6, 8)["head_dim"], 32)

    def test_a_width_the_heads_cannot_share_is_refused(self):
        for width, heads in ((100, 3), (126, 2), (130, 4)):
            with self.assertRaises(ValueError):
                lab.blank_config(QWEN, width, 4, heads)

    def test_sizes_are_kept_within_reason(self):
        config = lab.blank_config(QWEN, 10 ** 9, 10 ** 9, 4)
        self.assertEqual((config["hidden_size"], config["num_hidden_layers"]), (lab.MOST_WIDTH, lab.MOST_DEPTH))
        self.assertEqual(lab.blank_config(QWEN, 2, 1, 1)["hidden_size"], 16)

    def test_a_design_that_does_not_describe_itself_is_only_made_at_its_own_size(self):
        old = {"model_type": "gpt2", "n_embd": 768, "n_layer": 12}
        self.assertEqual(lab.blank_config(old, 0, 0, 0), old)
        with self.assertRaises(ValueError):
            lab.blank_config(old, 128, 4, 4)


class Templated:
    chat_template = "yes"

    def apply_chat_template(self, messages, tokenize=False):
        return "".join(f"<{part['role']}>{part['content']}" for part in messages)


class Reading(unittest.TestCase):
    def write(self, lines):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        file = Path(folder.name) / "train.jsonl"
        file.write_text("\n".join(lines) + "\n", encoding="utf-8")
        return file

    def test_text_alone_and_conversations_alone_are_left_as_they_are(self):
        text = self.write([json.dumps({"text": "one"}), "not json", json.dumps({"other": 1}), json.dumps({"text": "two"})])
        self.assertEqual(lab.pieces(text, Templated()), [{"text": "one"}, {"text": "two"}])
        said = {"messages": [{"role": "user", "content": "hi"}, {"role": "assistant", "content": "hello"}]}
        self.assertEqual(lab.pieces(self.write([json.dumps(said)]), Templated()), [said])

    def test_mixed_with_text_a_conversation_is_written_out(self):
        said = {"messages": [{"role": "user", "content": "hi"}, {"role": "assistant", "content": "hello"}]}
        file = self.write([json.dumps({"text": "one"}), json.dumps(said)])
        self.assertEqual(lab.pieces(file, Templated()), [{"text": "one"}, {"text": "<user>hi<assistant>hello"}])

        class Plain:
            chat_template = None

        self.assertEqual(lab.pieces(file, Plain())[1], {"text": "hi\n\nhello"})

    def test_a_missing_file_is_nothing_to_read(self):
        self.assertEqual(lab.pieces(Path("/nonexistent/train.jsonl"), Templated()), [])


class SmallSets(unittest.TestCase):
    def test_a_set_smaller_than_a_batch_goes_round_again(self):
        class Set(list):
            def process(self, item):
                return item * 2

        short = lab.filled(Set([1, 2, 3]), 8)
        self.assertEqual(len(short), 8)
        self.assertEqual([short[at] for at in range(8)], [1, 2, 3, 1, 2, 3, 1, 2])
        # What the trainer asks of a set is still answered by the set.
        self.assertEqual(short.process(4), 8)

    def test_a_set_that_is_big_enough_is_left_alone(self):
        whole = [1, 2, 3, 4]
        self.assertIs(lab.filled(whole, 4), whole)
        self.assertIs(lab.filled(whole, 2), whole)


if __name__ == "__main__":
    unittest.main()
