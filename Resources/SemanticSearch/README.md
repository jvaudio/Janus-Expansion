# Semantic search model

Quick Insert's "Related by meaning" results rank snippets with on-device sentence embeddings.

- `MiniLM.mlmodelc` — [sentence-transformers/all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2)
  (revision `1110a243fdf4706b3f48f1d95db1a4f5529b4d41`), converted to a Core ML program with
  mean pooling and L2 normalization built in, int8 weights (about 22 MB). Inputs `input_ids` and
  `attention_mask` (Int32, 1 × 1…256); output `embedding` (1 × 384).
- `vocab.txt` — the model's BERT uncased WordPiece vocabulary. `WordPieceTokenizer` in JanusCore
  reproduces Hugging Face's tokenizer; `WordPieceTokenizerTests` checks it against ids from it.
- `LICENSE` — Apache License 2.0, which covers the model and vocabulary.

`script/convert_semantic_model.py` regenerates the model and vocabulary. `script/build_and_run.sh`
copies this folder to `Janus.app/Contents/Resources/SemanticSearch/`.
