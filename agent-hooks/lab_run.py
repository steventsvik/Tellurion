#!/usr/bin/env python3
"""Tellurion's Model Lab: one training run or one answer, with MLX, reported as lines of JSON.

    lab_run.py check                      what's installed, as one line
    lab_run.py train --model M --data D --out O [options]
    lab_run.py answer --model M [--adapter A] --prompt P [--max-tokens N]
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


def train(options):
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

    say("started", examples=len(train_set), held_back=len(valid_set), steps=args.iters,
        resumed=bool(args.resume_adapter_file))
    lora.train_model(args, model, train_set, valid_set, Report())
    say("done", adapter=args.adapter_path, seconds=round(time.time() - began, 1),
        memory=float(mx.get_peak_memory()) / 1e9)


def answer(options):
    from mlx_lm import load, stream_generate
    from mlx_lm.sample_utils import make_sampler

    say("loading", what="model")
    model, tokenizer = load(options.model, adapter_path=options.adapter or None)
    messages = []
    if options.system:
        messages.append({"role": "system", "content": options.system})
    messages.append({"role": "user", "content": options.prompt})
    if getattr(tokenizer, "chat_template", None):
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
    run.add_argument("--kind", choices=("lora", "dora"), default="lora")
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
