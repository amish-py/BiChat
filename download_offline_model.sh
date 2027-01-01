#!/bin/sh
set -eu

mkdir -p assets/models
curl --fail --location --retry 3 \
  --output assets/models/qwen2.5-0.5b-instruct-q2_k.gguf \
  https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q2_k.gguf

echo "9ee36184e616dfc76df4f5dd66f908dbde6979524ae36e6cefb67f532f798cb8  assets/models/qwen2.5-0.5b-instruct-q2_k.gguf" \
  | shasum --check
