"""Rebuilds Resources/SemanticSearch/ from sentence-transformers/all-MiniLM-L6-v2.

Converts the model to a Core ML program that mean-pools and L2-normalizes (what
sentence-transformers computes), quantizes the weights to int8, compiles it, and copies the
WordPiece vocabulary. Retrieval quality matches the PyTorch model.

    python3 -m venv /tmp/minilm-venv   # on an internal disk; AppleDouble files break venvs
    /tmp/minilm-venv/bin/pip install torch==2.5.1 transformers==4.46.3 coremltools==8.1 numpy
    /tmp/minilm-venv/bin/python script/convert_semantic_model.py
"""

import pathlib
import shutil
import subprocess
import tempfile

import coremltools as ct
import numpy as np
import torch
from coremltools.optimize.coreml import OpLinearQuantizerConfig, OptimizationConfig, linear_quantize_weights
from transformers import AutoModel, AutoTokenizer

NAME = "sentence-transformers/all-MiniLM-L6-v2"
REVISION = "1110a243fdf4706b3f48f1d95db1a4f5529b4d41"
MAX_TOKENS = 256
OUT = pathlib.Path(__file__).resolve().parent.parent / "Resources" / "SemanticSearch"


class Encoder(torch.nn.Module):
    """Token ids → mean-pooled, L2-normalized sentence embedding."""

    def __init__(self, bert):
        super().__init__()
        self.bert = bert

    def forward(self, input_ids, attention_mask):
        token_type_ids = torch.zeros_like(input_ids)
        hidden = self.bert(input_ids=input_ids, attention_mask=attention_mask, token_type_ids=token_type_ids)[0]
        mask = attention_mask.unsqueeze(-1).to(hidden.dtype)
        pooled = (hidden * mask).sum(1) / mask.sum(1).clamp(min=1e-9)
        return torch.nn.functional.normalize(pooled, p=2, dim=1)


def main():
    tokenizer = AutoTokenizer.from_pretrained(NAME, revision=REVISION)
    bert = AutoModel.from_pretrained(NAME, revision=REVISION, torchscript=True).eval()
    example = tokenizer(["hello world"], return_tensors="pt", padding="max_length", max_length=MAX_TOKENS)
    traced = torch.jit.trace(
        Encoder(bert).eval(),
        (example["input_ids"].to(torch.int32), example["attention_mask"].to(torch.int32)),
    )

    length = ct.RangeDim(lower_bound=1, upper_bound=MAX_TOKENS, default=64)
    fp16 = ct.convert(
        traced,
        inputs=[
            ct.TensorType(name="input_ids", shape=(1, length), dtype=np.int32),
            ct.TensorType(name="attention_mask", shape=(1, length), dtype=np.int32),
        ],
        outputs=[ct.TensorType(name="embedding")],
        minimum_deployment_target=ct.target.macOS14,
        compute_precision=ct.precision.FLOAT16,
        convert_to="mlprogram",
    )
    fp16.short_description = "all-MiniLM-L6-v2 sentence embeddings (mean pooled, L2 normalized). Apache-2.0."
    int8 = linear_quantize_weights(
        fp16,
        config=OptimizationConfig(global_config=OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8")),
    )

    with tempfile.TemporaryDirectory() as work:
        package = pathlib.Path(work) / "MiniLM.mlpackage"
        int8.save(str(package))
        subprocess.run(["xcrun", "coremlcompiler", "compile", str(package), work], check=True)
        OUT.mkdir(parents=True, exist_ok=True)
        shutil.rmtree(OUT / "MiniLM.mlmodelc", ignore_errors=True)
        shutil.copytree(pathlib.Path(work) / "MiniLM.mlmodelc", OUT / "MiniLM.mlmodelc")

    with tempfile.TemporaryDirectory() as work:
        tokenizer.save_pretrained(work)
        shutil.copy(pathlib.Path(work) / "vocab.txt", OUT / "vocab.txt")
    print(f"Wrote {OUT}")


if __name__ == "__main__":
    main()
