# Qwen4 → Flash-MoE tools

| File | What it does |
|---|---|
| `q4format.py` | Byte layouts and quantizers shared by everything below (MLX4, Q8_0, packed experts, n-gram rows) and the tensor plan |
| `convert_qwen4.py` | BF16 checkpoint (local dir or HF repo, read with HTTP ranges) → Flash-MoE files; optional upload to a HF repo |
| `qwen4_ref.py` | Numpy forward pass over a converted directory, token by token like the engine |
| `make_tiny_qwen4.py` | Tiny random Qwen4 whose weights sit exactly on the quantization grids, plus transformers reference logits |
| `mutation_check.py` | Confirms the tiny test catches typical porting mistakes |
| `qwen4_tokenizer.py` | Builds `tokenizer.json` / `tokenizer.bin` / `vocab.bin`: Qwen3.5's BPE (verified byte-for-byte against Qwen4's `tiktoken.model`) plus Qwen4's extra special tokens |
| `engine_check.py` | Inputs for and comparison of the Metal engine run (`metal_infer/infer --ppl` with `FLASH_MOE_DUMP_LOGITS`) |

CI:

* `.github/workflows/qwen4-engine-test.yml` — tiny model + transformers logits on Linux, then the Metal engine on a
  macOS runner, compared position by position: with and without the indexer file, attention on the GPU and on the
  CPU, and 8,800 tokens against the numpy reference.
* `.github/workflows/qwen4-convert.yml` — manual: converts `Qwen/Qwen4-35B-A3B` in 7 parallel jobs and uploads to a
  Hugging Face repo (needs the `HF_TOKEN` secret). Re-running skips files already uploaded.

Local test (needs torch + transformers ≥ 5.26 with Qwen4):

```bash
python make_tiny_qwen4.py --out /tmp/t/tiny_q4
python convert_qwen4.py --src /tmp/t/tiny_q4 --out /tmp/t/tiny_q4_fm
python qwen4_ref.py --model /tmp/t/tiny_q4_fm --tokens-json /tmp/t/tiny_q4/ref_tokens.json --compare /tmp/t/tiny_q4/ref_logits.npy
```

Output format (`config.json` → `flashmoe` section):

* `model_weights.bin/.json` — non-expert weights. Projections MLX 4-bit (engine's existing kernels);
  hyper-connection and PLE projections Q8_0; `(1+w)` RMSNorm weights and the `1/hc_count` scale inside the
  hyper-connection silu/sigmoid are folded in. `attn_hc.down_inj` = down rows then the `hc_count` inject rows.
* `packed_experts/layer_XX.bin` — 4-bit experts, same layout as the Qwen3.5 Flash-MoE files.
* `ngram/head_XX.bin` — PLE n-gram table, one file per hash head, 72-byte MLX4 rows (128 dims).
  Row = `hash % head_vocab_sizes[h]`; hash constants are in `config.json`.

* `tokenizer.json`, `tokenizer.bin`, `vocab.bin` — `--parts tokenizer`.

* `qsa_indexer.bin` — `--parts indexer`, 13.9 MB for the real model: the sparse-attention indexer. Past
  `indexer_budget` (2048) tokens each token attends to the 512 best groups of 4 earlier tokens, plus the unfinished
  group. One file: u64 header length, JSON header (sizes and tensor offsets from the data start), data at the next
  multiple of 64. A model without it attends to every token: the same up to 2051 tokens, not what the model was
  trained for after that.

Engine side: `metal_infer/qwen4_hc.inc` (hyper-connection boundaries, n-gram PLE, final mixer) hooked into
`fused_layer_forward`'s three command buffers, and `metal_infer/qwen4_qsa.inc` (sparse attention); kernels at the
end of `metal_infer/shaders.metal`.

Skipped: vision tower, MTP head.
