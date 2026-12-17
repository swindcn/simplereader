# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy==2.2.6", "onnx==1.18.0"]
# ///
"""Make a non-destructive storage-only FP16 candidate for the reader simulator."""
import hashlib
import json
from pathlib import Path
import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / ".piper-local/English-v1"
DEST = ROOT / ".piper-local/English-fp16"
MODELS = ROOT / "docs/version-planning/piper-models/manifest.json"


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def compact(path, expected):
    if sha(path) != expected:
        raise ValueError(f"Unverified model: {path.name}")
    model = onnx.load(path, load_external_data=False)
    graph = model.graph
    inputs = {v.name for v in graph.input}
    casts = []
    error = magnitude = 0.0
    for tensor in graph.initializer:
        if tensor.data_type != TensorProto.FLOAT or tensor.name in inputs or len(tensor.raw_data) < 4096:
            continue
        # Keep constants, shape math, small tensors and all graph operations at
        # their original precision. The runtime can fold the constant casts.
        values = numpy_helper.to_array(tensor)
        if values.ndim < 2 or not np.isfinite(values).all() or np.max(np.abs(values)) > 65504:
            continue
        half = values.astype(np.float16)
        diff = values - half.astype(np.float32)
        error += np.sum(diff * diff, dtype=np.float64)
        magnitude += np.sum(values * values, dtype=np.float64)
        original = tensor.name
        stored = original + "__lucid_fp16"
        tensor.CopyFrom(numpy_helper.from_array(half, stored))
        casts.append(helper.make_node("Cast", [stored], [original], to=TensorProto.FLOAT))
    if not casts or magnitude <= 0 or error / magnitude > 1e-6:
        raise ValueError(f"Unexpected weight error: {path.name}")
    original_nodes = list(graph.node)
    del graph.node[:]
    graph.node.extend(casts)
    graph.node.extend(original_nodes)
    onnx.checker.check_model(model)
    output = DEST / path.name
    onnx.save(model, output)
    if output.stat().st_size > path.stat().st_size * 0.6:
        raise ValueError("Insufficient storage reduction")
    return dict(source=expected, sha256=sha(output), originalBytes=path.stat().st_size,
                bytes=output.stat().st_size, tensors=len(casts), relativeL2=float((error/magnitude)**0.5))


if __name__ == "__main__":
    DEST.mkdir(exist_ok=True)
    results = {name: compact(SOURCE / (name + ".onnx"), info["converted"])
               for name, info in json.loads(MODELS.read_text()).items()}
    report = json.dumps(results, indent=2)
    (DEST / "weights.json").write_text(report + "\n")
    print(report)
