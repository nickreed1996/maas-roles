ggml_vulkan: Found 1 Vulkan devices:
ggml_vulkan: 0 = AMD Radeon VII (RADV VEGA20) (radv) | uma: 0 | fp16: 1 | bf16: 0 | fp4: 0 | warp size: 64 | shared memory: 65536 | int dot: 0 | matrix cores: none
| model                          |       size |     params | backend    | ngl | threads | n_batch | n_ubatch | type_k | type_v |  fa | nopo |            test |                  t/s |
| ------------------------------ | ---------: | ---------: | ---------- | --: | ------: | ------: | -------: | -----: | -----: | --: | ---: | --------------: | -------------------: |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |   0 |      32 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |           pp256 |         66.31 ± 0.05 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |   0 |      32 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |          pp1024 |         69.33 ± 0.53 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |   0 |      32 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |            tg64 |          8.57 ± 0.01 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |   0 |      64 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |           pp256 |         76.13 ± 0.26 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |   0 |      64 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |          pp1024 |         78.49 ± 2.74 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |   0 |      64 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |            tg64 |          7.62 ± 0.01 |

build: 78a8ae14b (11868)
