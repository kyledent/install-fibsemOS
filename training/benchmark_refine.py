#!/usr/bin/env python3
"""
Time Adaptive Milling model refinement on this GPU: seconds per training step
and peak GPU memory, for several batch sizes, repeated to show the spread.

Runs the same step as AM-model-training's own refinement: the same network
(FPN, EfficientNet-B6 encoder), loss, optimiser, mixed precision and input
size (1536 x 1024, RGB). The inputs are synthetic, so this measures the GPU
work only, not loading and augmenting images (done meanwhile by data-loader
processes).

    python benchmark_refine.py -w AM_SEM_All_V01.pth -o bench.json
    python benchmark_refine.py --batch-sizes 1 2 4 6 --repeats 3 --frozen-encoder
    python benchmark_refine.py --cpu --height 256 --width 384 --steps 2   # a quick check

Needs AM-model-training (docs/model-training.md).
"""

import argparse
import json
import platform
import statistics
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

CLASS_WEIGHTS = (1.0, 4.0, 3.0, 6.0, 2.0)  # background, GIS, lamella, crack, vacuum
NUM_CLASSES = len(CLASS_WEIGHTS)


def parse_args(argv=None):
    p = argparse.ArgumentParser(description="Benchmark Adaptive Milling model refinement.")
    p.add_argument("-w", "--weights", type=Path,
                   help="model to start from (default: random weights; the timing is the same)")
    p.add_argument("--batch-sizes", type=int, nargs="+", default=[1, 2, 4, 6])
    p.add_argument("--steps", type=int, default=20, help="timed steps per repeat (default: 20)")
    p.add_argument("--warmup", type=int, default=5, help="untimed steps first (default: 5)")
    p.add_argument("--repeats", type=int, default=3, help="repeats per batch size (default: 3)")
    p.add_argument("--height", type=int, default=1024)
    p.add_argument("--width", type=int, default=1536)
    p.add_argument("--frozen-encoder", action="store_true",
                   help="train only the decoder and head, as a quick in-session refinement might")
    p.add_argument("--no-input-grad", action="store_true",
                   help="do not require gradients on the input images (AM-model-training "
                        "0.1.0 does, which makes the backward pass run through the encoder "
                        "even when it is frozen)")
    p.add_argument("--gpu", type=int, default=0)
    p.add_argument("--cpu", action="store_true", help="run on the CPU (only for a quick check)")
    p.add_argument("--threads", type=int, help="PyTorch CPU threads")
    p.add_argument("-o", "--output", type=Path, help="write the results as JSON")
    return p.parse_args(argv)


def build_model(weights, frozen_encoder):
    from am_model_training.models import retrain_wrapper, smp_fpn

    model = retrain_wrapper(smp_fpn)(weights_file=weights) if weights else smp_fpn(pretrained=False)
    if frozen_encoder:
        for param in model.encoder.parameters():
            param.requires_grad = False
    return model


def run_repeat(torch, model, loss_fn, device, batch, args):
    """Seconds per step for each timed step, and the peak GPU memory in bytes."""
    from torch.amp import GradScaler, autocast

    params = [p for p in model.parameters() if p.requires_grad]
    optimizer = torch.optim.AdamW(params, lr=3e-4)
    scaler = GradScaler(device=device.type) if device.type == "cuda" else None
    gen = torch.Generator(device="cpu").manual_seed(batch)
    images = (torch.rand(batch, 3, args.height, args.width, generator=gen) * 2 - 1).to(device)
    labels = torch.randint(0, NUM_CLASSES, (batch, 1, args.height, args.width),
                           generator=gen).to(device)
    if device.type == "cuda":
        torch.cuda.synchronize(device)
        torch.cuda.reset_peak_memory_stats(device)

    times = []
    for step in range(args.warmup + args.steps):
        start = time.perf_counter()
        inputs = images if args.no_input_grad else images.detach().requires_grad_()
        optimizer.zero_grad()
        with autocast(device.type):
            loss = loss_fn(model(inputs), labels)
        if scaler is not None:
            scaler.scale(loss).backward()
            scaler.step(optimizer)
            scaler.update()
        else:
            loss.backward()
            optimizer.step()
        if device.type == "cuda":
            torch.cuda.synchronize(device)
        if step >= args.warmup:
            times.append(time.perf_counter() - start)
    peak = torch.cuda.max_memory_allocated(device) if device.type == "cuda" else None
    return times, peak


def environment(torch, device):
    info = {
        "date": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "host_python": platform.python_version(),
        "torch": torch.__version__,
        "torch_cuda": torch.version.cuda,
        "device": str(device),
    }
    if device.type == "cuda":
        props = torch.cuda.get_device_properties(device)
        info.update(gpu=props.name, gpu_memory_gb=round(props.total_memory / 1e9, 1),
                    gpu_capability=f"{props.major}.{props.minor}")
    image_json = Path("/opt/am-training/image.json")
    if image_json.exists():
        info["image"] = json.loads(image_json.read_text())
    return info


def main(argv=None):
    args = parse_args(argv)
    import torch

    from am_model_training.losses import compound_loss

    if args.threads:
        torch.set_num_threads(args.threads)
    if args.cpu:
        device = torch.device("cpu")
    elif torch.cuda.is_available():
        device = torch.device(f"cuda:{args.gpu}")
    else:
        sys.exit("No CUDA GPU visible. Use --cpu for a quick check.")
    torch.manual_seed(0)
    torch.backends.cudnn.benchmark = True

    env = environment(torch, device)
    print(json.dumps(env, indent=2))
    model = build_model(args.weights, args.frozen_encoder).to(device).train()
    trainable = sum(p.numel() for p in model.parameters() if p.requires_grad)
    loss_fn = compound_loss(torch.tensor(CLASS_WEIGHTS, device=device), alpha=0.5)

    results = []
    print(f"\ninput {args.width}x{args.height}, trainable parameters {trainable / 1e6:.1f} M, "
          f"encoder {'frozen' if args.frozen_encoder else 'trained'}, "
          f"input gradients {'off' if args.no_input_grad else 'on (as AM-model-training 0.1.0)'}")
    print(f"{'batch':>5}  {'s/step':>8}  {'spread':>15}  {'images/s':>8}  {'peak GB':>7}")
    for batch in args.batch_sizes:
        row = {"batch": batch, "repeats": []}
        try:
            for _ in range(args.repeats):
                times, peak = run_repeat(torch, model, loss_fn, device, batch, args)
                row["repeats"].append({"median_s": statistics.median(times),
                                       "min_s": min(times), "max_s": max(times),
                                       "peak_bytes": peak})
        except torch.cuda.OutOfMemoryError:
            row["error"] = "out of GPU memory"
            torch.cuda.empty_cache()
            print(f"{batch:>5}  out of GPU memory")
            results.append(row)
            continue
        medians = [r["median_s"] for r in row["repeats"]]
        row["median_s"] = statistics.median(medians)
        row["images_per_s"] = batch / row["median_s"]
        peaks = [r["peak_bytes"] for r in row["repeats"] if r["peak_bytes"] is not None]
        row["peak_gb"] = max(peaks) / 1e9 if peaks else None
        spread = f"{min(medians):.3f}-{max(medians):.3f}"
        peak_text = f"{row['peak_gb']:.1f}" if row["peak_gb"] is not None else "-"
        print(f"{batch:>5}  {row['median_s']:8.3f}  {spread:>15}  "
              f"{row['images_per_s']:8.2f}  {peak_text:>7}")
        results.append(row)

    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(
            {"environment": env, "settings": {k: str(v) if isinstance(v, Path) else v
                                              for k, v in vars(args).items()},
             "trainable_parameters": trainable, "results": results}, indent=2) + "\n")
        print(f"\nResults: {args.output}")


if __name__ == "__main__":
    main()
