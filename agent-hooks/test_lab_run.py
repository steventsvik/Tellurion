#!/usr/bin/env python3
"""The Model Lab's runner, where it decides things without MLX: the design of a blank
model, what it reads, and which models it won't load."""
import importlib.util
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import types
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


class OnlyData(unittest.TestCase):
    """A model that names Python of its own is refused before anything of MLX's is touched:
    none of these tests has MLX to load it with."""

    def model(self, config=None, tokenizer=None):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        if config is not None:
            (Path(folder.name) / "config.json").write_text(config if isinstance(config, str) else json.dumps(config), encoding="utf-8")
        if tokenizer is not None:
            (Path(folder.name) / "tokenizer_config.json").write_text(
                tokenizer if isinstance(tokenizer, str) else json.dumps(tokenizer), encoding="utf-8")
        # What the model would run, were it loaded: it leaves a mark beside itself.
        (Path(folder.name) / "model.py").write_text(
            "import pathlib\npathlib.Path(__file__).with_name('ran').write_text('x')\n", encoding="utf-8")
        return folder.name

    def options(self, **more):
        return types.SimpleNamespace(**{"adapter": None, "resume": None, "kind": "lora", **more})

    def test_a_model_of_settings_and_weights_is_let_through(self):
        lab.only_data(self.model(QWEN))
        lab.only_data(self.model(QWEN, {"tokenizer_class": "Qwen2Tokenizer"}))
        # What the other libraries read for their own loading isn't the lab's business.
        lab.only_data(self.model(dict(QWEN, auto_map={"AutoConfig": "configuration.Config"})))

    def test_a_model_that_names_its_own_python_is_refused(self):
        for config in (dict(QWEN, model_file="model.py"), dict(QWEN, model_file=None), dict(QWEN, model_file=""),
                       '{"model_type": "qwen2", "model\\u005ffile": "model.py"}',
                       '{"model_file": "model.py", "model_type": "qwen2", "model_file": null}'):
            with self.assertRaises(ValueError) as refused:
                lab.only_data(self.model(config))
            self.assertIn("model_file", str(refused.exception))
            self.assertIn("Python of its own", str(refused.exception))

    def test_a_tokenizer_that_names_its_own_python_is_refused(self):
        with self.assertRaises(ValueError) as refused:
            lab.only_data(self.model(QWEN, {"auto_map": {"AutoTokenizer": ["tokenization.Mine", None]}}))
        self.assertIn("auto_map", str(refused.exception))

    def test_settings_that_cannot_be_read_are_refused(self):
        for config, tokenizer in ((None, None), ("not json", None), ("[1, 2]", None), (QWEN, "not json"), (QWEN, "[]")):
            with self.assertRaises(ValueError):
                lab.only_data(self.model(config, tokenizer))

    def test_a_name_to_download_is_refused(self):
        # The library would fetch it with its Python files, then run them.
        for name in ("someone/model", "", os.path.join(self.model(QWEN), "config.json")):
            with self.assertRaises(ValueError):
                lab.only_data(name)

    def test_every_way_of_loading_refuses_before_it_loads(self):
        bad = self.model(dict(QWEN, model_file="model.py"))
        good = self.model(QWEN)
        made = self.model(dict(QWEN, model_file="model.py"))
        for load, options in (
            (lab.train, self.options(model=bad)),
            (lab.answer, self.options(model=bad)),
            (lab.scratch, self.options(model=bad, kind="scratch")),
            # Carried on, a from-scratch run reads the design back from its own folder.
            (lab.scratch, self.options(model=good, kind="scratch", out=made, resume=os.path.join(made, "model.safetensors"))),
        ):
            with self.assertRaises(ValueError) as refused:
                load(options)
            self.assertIn("model_file", str(refused.exception))
        self.assertFalse(os.path.exists(os.path.join(bad, "ran")))
        self.assertFalse(os.path.exists(os.path.join(made, "ran")))

    def test_the_app_is_told_why_in_words(self):
        bad = self.model(dict(QWEN, model_file="model.py"))
        said, out, argv, stdout = io.StringIO(), lab.OUT, sys.argv, sys.stdout
        lab.OUT = said
        sys.argv = ["lab_run.py", "answer", "--model", bad, "--prompt", "hello"]
        try:
            self.assertEqual(lab.main(), 1)
        finally:
            lab.OUT, sys.argv, sys.stdout = out, argv, stdout
        events = [json.loads(line) for line in said.getvalue().splitlines()]
        self.assertEqual(events[-1]["event"], "error")
        self.assertIn("model_file in its config.json", events[-1]["message"])
        self.assertFalse(os.path.exists(os.path.join(bad, "ran")))


if __name__ == "__main__":
    unittest.main()
