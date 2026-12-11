#!/usr/bin/env python3
"""Tellurion's Model Lab: one training run or one answer, with MLX, reported as lines of JSON.

    lab_run.py check                      what's installed, as one line
    lab_run.py train --model M --data D --out O [options]
    lab_run.py train --kind scratch --model M --data D --out O [--width W --depth L --heads H]
                                          a new model of M's design with blank weights, trained
                                          on D and written to O as a whole model
    lab_run.py answer --model M [--adapter A] --prompt P [--max-tokens N] [--raw]
    lab_run.py fetch --repo ORG/NAME      download a model into Hugging Face's cache

The app starts this with the Python of the lab's own environment and reads its standard
output: one JSON object per line, each with an "event". Everything the libraries print
themselves goes to standard error, so a line here is always ours.

A run is stopped with SIGTERM (it says "stopped" and leaves the last checkpoint) and paused
with SIGSTOP; nothing here has to know about either.
"""
import argparse
import json
import os
import signal
import sys
import time

OUT = sys.stdout


def say(event, **more):
    OUT.write(json.dumps({"event": event, **more}, ensure_ascii=True) + "\n")
    OUT.flush()


def versions():
    found = {"python": ".".join(str(part) for part in sys.version_info[:3])}
    for name in ("mlx", "mlx_lm"):
        try:
            from importlib import metadata
            found[name] = metadata.version(name.replace("_", "-"))
        except Exception:  # noqa: BLE001 - not installed, or installed oddly
            found[name] = None
    return found


class Stopped(Exception):
    pass


def on_term(*_):
    raise Stopped()


def count(tree):
    """How many numbers are in a tree of arrays."""
    from mlx.utils import tree_flatten
    return sum(value.size for _, value in tree_flatten(tree))


class AtLeast:
    """A set that's never smaller than one batch: a short one goes round again. The trainer
    refuses a set smaller than a batch outright, and the handful of examples held back from
    a small set is exactly that."""

    def __init__(self, data, least):
        self._data = data
        self._least = least

    def __len__(self):
        return max(len(self._data), self._least)

    def __getitem__(self, index):
        return self._data[index % len(self._data)]

    def __getattr__(self, name):
        return getattr(self._data, name)


def filled(data, batch):
    return data if len(data) >= batch else AtLeast(data, batch)


def only_data(folder):
    """Refuses a model that would run Python of its own. The library runs the file a
    config.json names as its "model_file" as soon as the model is loaded, and a tokenizer's
    "auto_map" names code the same way; a model here is weights and settings, nothing more.
    Anything that isn't a folder is refused too: the library would take it for the name of
    a model to download, Python and all."""
    if not os.path.isdir(folder):
        raise ValueError("The model isn't a folder on this Mac.")
    try:
        with open(os.path.join(folder, "config.json"), encoding="utf-8") as file:
            config = json.load(file)
    except (OSError, ValueError):
        config = None
    if not isinstance(config, dict):
        raise ValueError("This model's config.json can't be read, so the lab won't load it.")
    if "model_file" in config:
        raise ValueError(OWN_CODE.format("model_file in its config.json"))
    settings = os.path.join(folder, "tokenizer_config.json")
    if os.path.lexists(settings):
        try:
            with open(settings, encoding="utf-8") as file:
                tokenizer = json.load(file)
        except (OSError, ValueError):
            tokenizer = None
        if not isinstance(tokenizer, dict):
            raise ValueError("This model's tokenizer_config.json can't be read, so the lab won't load it.")
        if "auto_map" in tokenizer:
            raise ValueError(OWN_CODE.format("auto_map in its tokenizer_config.json"))


OWN_CODE = ("This model asks to run Python of its own when it's loaded ({}). "
            "The lab only loads models that are plain data, so it won't load this one.")


def train(options):
    only_data(options.model)
    import types

    import mlx.core as mx
    from mlx_lm import load
    from mlx_lm import lora
    from mlx_lm.tuner.callbacks import TrainingCallback
    from mlx_lm.tuner.datasets import load_dataset

    args = dict(lora.CONFIG_DEFAULTS)
    args.update(
        model=options.model, data=options.data, adapter_path=options.out, train=True,
        fine_tune_type=options.kind, num_layers=options.layers, batch_size=options.batch,
        iters=options.iters, learning_rate=options.rate, max_seq_length=options.length,
        steps_per_report=options.report, steps_per_eval=options.evaluate, save_every=options.save,
        val_batches=options.val_batches, mask_prompt=options.mask_prompt, seed=options.seed,
        grad_checkpoint=options.grad_checkpoint, resume_adapter_file=options.resume,
        lora_parameters={"rank": options.rank, "dropout": options.dropout, "scale": options.scale},
    )
    args = types.SimpleNamespace(**args)
    began = time.time()

    say("loading", what="model")
    model, tokenizer = load(args.model)
    say("loading", what="data")
    train_set, valid_set, _ = load_dataset(args, tokenizer)
    if not len(train_set):
        raise ValueError("There is nothing to train on: train.jsonl is missing or empty.")
    if not len(valid_set):
        raise ValueError("There is nothing to check against: valid.jsonl is missing or empty.")
    examples, held = len(train_set), len(valid_set)
    train_set, valid_set = filled(train_set, args.batch_size), filled(valid_set, args.batch_size)
    layers = len(model.layers)
    if args.num_layers > layers or args.num_layers < 0:
        args.num_layers = layers
    total = count(model.parameters())

    class Report(TrainingCallback):
        first = True

        def on_train_loss_report(self, info):
            if Report.first:
                # The adapters exist by the first report: say how much of the model is learning.
                Report.first = False
                say("model", layers=layers, training_layers=args.num_layers, parameters=total,
                    trainable=count(model.trainable_parameters()))
            step = int(info["iteration"])
            say("train", step=step, of=args.iters, loss=float(info["train_loss"]),
                rate=float(info["learning_rate"]), steps_per_second=float(info["iterations_per_second"]),
                tokens_per_second=float(info["tokens_per_second"]), tokens=int(info["trained_tokens"]),
                memory=float(info["peak_memory"]), seconds=round(time.time() - began, 1))
            if step % args.save_every == 0 or step == args.iters:
                say("saved", step=step, file=os.path.join(args.adapter_path, "adapters.safetensors"))

        def on_val_loss_report(self, info):
            say("check", step=int(info["iteration"]), loss=float(info["val_loss"]),
                seconds=float(info.get("val_time", 0)))

    say("started", examples=examples, held_back=held, steps=args.iters, resumed=bool(args.resume_adapter_file))
    lora.train_model(args, model, train_set, valid_set, Report())
    say("done", adapter=args.adapter_path, seconds=round(time.time() - began, 1),
        memory=float(mx.get_peak_memory()) / 1e9)

# What a from-scratch run may be asked for, whatever its arguments say.
MOST_WIDTH = 8192
MOST_DEPTH = 128
SHAPE_KEYS = ("hidden_size", "num_hidden_layers", "num_attention_heads", "intermediate_size")


def blank_config(config, width, depth, heads):
    """The model's design with another size: `width` numbers a token, `depth` layers and
    `heads` heads, each 0 to keep the model's own. Nothing about its weights is kept."""
    config = dict(config)
    for key in ("quantization", "quantization_config", "_name_or_path", "torch_dtype"):
        config.pop(key, None)
    if not (width or depth or heads):
        return config
    missing = [key for key in SHAPE_KEYS if not isinstance(config.get(key), int)]
    if missing:
        raise ValueError("This model's design can't be resized (it doesn't describe its " + ", ".join(missing)
                         + "). Train it at its own size instead.")
    old_width, old_heads = config["hidden_size"], config["num_attention_heads"]
    width = min(max(int(width or old_width), 16), MOST_WIDTH)
    depth = min(max(int(depth or config["num_hidden_layers"]), 1), MOST_DEPTH)
    heads = min(max(int(heads or old_heads), 1), 256)
    if width % heads or (width // heads) % 2:
        raise ValueError(f"A width of {width} can't be shared between {heads} heads: each head needs an even share.")
    # The middle of each layer keeps its proportion to the width, in a round size.
    middle = max(int(round(config["intermediate_size"] * width / old_width / 16)) * 16, 16)
    config.update(hidden_size=width, num_hidden_layers=depth, num_attention_heads=heads, intermediate_size=middle)
    shared = config.get("num_key_value_heads")
    if isinstance(shared, int):
        # As many shared heads as the model had, or the nearest number the new heads divide by.
        config["num_key_value_heads"] = max(n for n in range(1, min(shared, heads) + 1) if heads % n == 0)
    if isinstance(config.get("head_dim"), int):
        config["head_dim"] = width // heads
    return config


def blank(model, seed):
    """Fresh weights: small random numbers in every table, ones and zeros where a model
    starts from them. What the library's own layers start with suits loading, not learning."""
    import mlx.core as mx
    from mlx.utils import tree_flatten, tree_unflatten

    mx.random.seed(seed)
    fresh = []
    for name, value in tree_flatten(model.parameters()):
        if value.ndim >= 2:
            value = mx.random.normal(value.shape, scale=0.02)
        elif name.endswith("bias"):
            value = mx.zeros(value.shape)
        else:
            value = mx.ones(value.shape)
        fresh.append((name, value.astype(mx.float32)))
    model.update(tree_unflatten(fresh))
    mx.eval(model.parameters())


def pieces(file, tokenizer):
    """A file of things to read, all in one form. Plain text and conversations can't be
    mixed in one set, so where both are there each conversation is written out as the text
    the model would see it as."""
    found = []
    if file.is_file():
        with open(file, encoding="utf-8") as lines:
            for line in lines:
                try:
                    piece = json.loads(line)
                except ValueError:
                    continue
                if isinstance(piece, dict) and (isinstance(piece.get("text"), str) or isinstance(piece.get("messages"), list)):
                    found.append(piece)
    if any("text" in piece for piece in found) and any("messages" in piece for piece in found):
        written = getattr(tokenizer, "chat_template", None)
        for at, piece in enumerate(found):
            if "text" in piece:
                continue
            said = piece["messages"]
            found[at] = {"text": tokenizer.apply_chat_template(said, tokenize=False) if written
                         else "\n\n".join(str(part.get("content", "")) for part in said if isinstance(part, dict))}
    return found


def scratch(options):
    """A new model from nothing: the design and the tokenizer of `--model`, none of what it
    knows. The folder it writes is a whole model, loadable from its first checkpoint on."""
    only_data(options.model)
    if options.resume:
        only_data(options.out)
    import glob
    import types
    from pathlib import Path

    import mlx.core as mx
    import mlx.optimizers as optim
    from mlx_lm import lora
    from mlx_lm.tuner.callbacks import TrainingCallback
    from mlx_lm.tuner.datasets import CacheDataset, create_dataset
    from mlx_lm.tuner.trainer import TrainingArgs
    from mlx_lm.tuner.trainer import train as run
    from mlx_lm.utils import _get_classes, load_config, load_tokenizer, save_config

    began = time.time()
    source = Path(options.model)
    if not source.is_dir():
        raise ValueError("The model to take the design from isn't a folder on this Mac.")
    out = Path(options.out)
    weights = out / "model.safetensors"
    resuming = bool(options.resume)

    say("loading", what="design")
    if resuming:
        config = load_config(out)
    else:
        config = blank_config(load_config(source), options.width, options.depth, options.heads)
    model_class, args_class = _get_classes(config)
    model = model_class(args_class.from_dict(config))
    if resuming:
        model.load_weights(options.resume, strict=True)
    else:
        blank(model, options.seed)
    tokenizer = load_tokenizer(source)
    total = count(model.parameters())

    say("loading", what="data")
    data = dict(lora.CONFIG_DEFAULTS)
    data.update(data=options.data, train=True, test=False, mask_prompt=False)
    data = types.SimpleNamespace(**data)
    train_set, valid_set = (create_dataset(pieces(Path(options.data) / name, tokenizer), tokenizer, data)
                            for name in ("train.jsonl", "valid.jsonl"))
    if not len(train_set):
        raise ValueError("There is nothing to train on: train.jsonl is missing or empty.")
    if not len(valid_set):
        raise ValueError("There is nothing to check against: valid.jsonl is missing or empty.")

    examples, held = len(train_set), len(valid_set)
    train_set, valid_set = filled(train_set, options.batch), filled(valid_set, options.batch)

    if not resuming:
        # The folder is a model from here on: a design, a tokenizer, and weights at each save.
        out.mkdir(parents=True, exist_ok=True)
        save_config(dict(config), out / "config.json")
        tokenizer.save_pretrained(str(out))

    # Up gently, then down slowly: a blank model takes big steps badly at first.
    warm = min(max(options.iters // 20, 1), 500)
    rate = options.rate
    if resuming:
        # Carried on: the gentle start is behind it, and so is the top of the slope.
        rate = optim.cosine_decay(rate / 2, options.iters, rate / 10)
    elif options.iters > warm + 1:
        rate = optim.join_schedules(
            [optim.linear_schedule(rate / 50, rate, warm), optim.cosine_decay(rate, options.iters - warm, rate / 10)], [warm])
    optimizer = optim.AdamW(learning_rate=rate, weight_decay=0.01)
    layers = len(model.layers)

    def tidy():
        # The trainer leaves a numbered copy of every checkpoint; one whole model is enough.
        for extra in glob.glob(str(out / "*_adapters.safetensors")):
            try:
                os.remove(extra)
            except OSError:
                pass

    class Report(TrainingCallback):
        first = True
        kept = 0

        def on_train_loss_report(self, info):
            if Report.first:
                Report.first = False
                say("model", layers=layers, training_layers=layers, parameters=total, trainable=count(model.trainable_parameters()))
            step = int(info["iteration"])
            say("train", step=step, of=options.iters, loss=float(info["train_loss"]),
                rate=float(info["learning_rate"]), steps_per_second=float(info["iterations_per_second"]),
                tokens_per_second=float(info["tokens_per_second"]), tokens=int(info["trained_tokens"]),
                memory=float(info["peak_memory"]), seconds=round(time.time() - began, 1))
            tidy()
            # A save at this very step comes after this report: the last one before it is on disk.
            kept = ((step - 1) // options.save) * options.save
            if kept > Report.kept:
                Report.kept = kept
                say("saved", step=kept, file=str(weights))

        def on_val_loss_report(self, info):
            say("check", step=int(info["iteration"]), loss=float(info["val_loss"]), seconds=float(info.get("val_time", 0)))

    say("started", examples=examples, held_back=held, steps=options.iters, resumed=resuming)
    mx.random.seed(options.seed + (1 if resuming else 0))
    settings = TrainingArgs(
        batch_size=options.batch, iters=options.iters, val_batches=options.val_batches,
        steps_per_report=options.report, steps_per_eval=options.evaluate, steps_per_save=options.save,
        max_seq_length=options.length, adapter_file=str(weights), grad_checkpoint=options.grad_checkpoint)
    try:
        run(model, optimizer, CacheDataset(train_set), CacheDataset(valid_set), args=settings, training_callback=Report())
    finally:
        tidy()
    say("saved", step=options.iters, file=str(weights))
    say("done", adapter=str(out), seconds=round(time.time() - began, 1), memory=float(mx.get_peak_memory()) / 1e9)


def answer(options):
    only_data(options.model)
    from mlx_lm import load, stream_generate
    from mlx_lm.sample_utils import make_sampler

    say("loading", what="model")
    model, tokenizer = load(options.model, adapter_path=options.adapter or None)
    messages = []
    if options.system:
        messages.append({"role": "system", "content": options.system})
    messages.append({"role": "user", "content": options.prompt})
    if getattr(tokenizer, "chat_template", None) and not options.raw:
        prompt = tokenizer.apply_chat_template(messages, add_generation_prompt=True)
    else:
        prompt = options.prompt
    said = 0
    last = None
    for part in stream_generate(model, tokenizer, prompt, max_tokens=options.max_tokens,
                                sampler=make_sampler(temp=options.temperature)):
        last = part
        if part.text:
            said += 1
            say("text", text=part.text)
    say("done", tokens=getattr(last, "generation_tokens", said),
        tokens_per_second=float(getattr(last, "generation_tps", 0) or 0),
        memory=float(getattr(last, "peak_memory", 0) or 0))


def fetch(options):
    """Downloads a model into Hugging Face's own cache, where every MLX tool looks."""
    from huggingface_hub import snapshot_download

    say("loading", what="download")
    folder = snapshot_download(options.repo, allow_patterns=["*.json", "*.safetensors", "*.txt", "*.model", "*.jinja"])
    say("fetched", folder=folder)


def main():
    parser = argparse.ArgumentParser(prog="lab_run.py")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("check")

    run = commands.add_parser("train")
    run.add_argument("--model", required=True)
    run.add_argument("--data", required=True)
    run.add_argument("--out", required=True)
    run.add_argument("--kind", choices=("lora", "dora", "scratch"), default="lora")
    run.add_argument("--width", type=int, default=0)
    run.add_argument("--depth", type=int, default=0)
    run.add_argument("--heads", type=int, default=0)
    run.add_argument("--iters", type=int, default=300)
    run.add_argument("--layers", type=int, default=16)
    run.add_argument("--rank", type=int, default=8)
    run.add_argument("--scale", type=float, default=20.0)
    run.add_argument("--dropout", type=float, default=0.0)
    run.add_argument("--batch", type=int, default=2)
    run.add_argument("--rate", type=float, default=1e-4)
    run.add_argument("--length", type=int, default=1024)
    run.add_argument("--report", type=int, default=5)
    run.add_argument("--evaluate", type=int, default=50)
    run.add_argument("--val-batches", type=int, default=10)
    run.add_argument("--save", type=int, default=50)
    run.add_argument("--seed", type=int, default=0)
    run.add_argument("--resume")
    run.add_argument("--mask-prompt", action="store_true")
    run.add_argument("--grad-checkpoint", action="store_true")

    get = commands.add_parser("fetch")
    get.add_argument("--repo", required=True)

    ask = commands.add_parser("answer")
    ask.add_argument("--model", required=True)
    ask.add_argument("--adapter")
    ask.add_argument("--prompt", required=True)
    ask.add_argument("--system")
    ask.add_argument("--max-tokens", type=int, default=400)
    ask.add_argument("--temperature", type=float, default=0.0)
    ask.add_argument("--raw", action="store_true", help="carry the text on as written, with no chat wrapping")

    options = parser.parse_args()
    if options.command == "check":
        say("versions", **versions())
        return 0

    # From here on only our own lines go to standard output: the libraries' progress bars
    # and notes go to standard error with everything else they print.
    sys.stdout = sys.stderr
    signal.signal(signal.SIGTERM, on_term)
    try:
        say("hello", **versions())
        if options.command == "train" and options.kind == "scratch":
            scratch(options)
        else:
            {"train": train, "answer": answer, "fetch": fetch}[options.command](options)
        return 0
    except (Stopped, KeyboardInterrupt):
        say("stopped")
        return 0
    except BaseException as error:  # noqa: BLE001 - whatever went wrong, the app is told in words
        if isinstance(error, SystemExit):
            raise
        text = str(error).strip() or type(error).__name__
        if isinstance(error, ModuleNotFoundError):
            text = f"The lab's Python is missing {error.name}. Set the lab up again from its window."
        say("error", message=text[:2000], kind=type(error).__name__)
        return 1


if __name__ == "__main__":
    sys.exit(main())
