# Bundled BitAi model

The application packages `qwen2.5-0.5b-instruct-q2_k.gguf`, the Q2_K
quantization of Qwen2.5-0.5B-Instruct, from
[Qwen/Qwen2.5-0.5B-Instruct-GGUF](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF).

- Approximate size: 396 MiB
- SHA-256: `9ee36184e616dfc76df4f5dd66f908dbde6979524ae36e6cefb67f532f798cb8`
- License: Apache-2.0 (included as `LICENSE-QWEN-2.5.txt`)

The model file is intentionally excluded from Git because it exceeds GitHub's
100 MB per-file limit. Run `sh download_offline_model.sh` from the repository
root before building; Flutter then embeds the model in the installable app.
