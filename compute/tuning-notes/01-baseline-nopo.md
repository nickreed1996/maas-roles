ggml_vulkan: Found 1 Vulkan devices:
ggml_vulkan: 0 = AMD Radeon VII (RADV VEGA20) (radv) | uma: 0 | fp16: 1 | bf16: 0 | fp4: 0 | warp size: 64 | shared memory: 65536 | int dot: 0 | matrix cores: none
| model                          |       size |     params | backend    | ngl |  n_cpu_moe | n_batch | n_ubatch | type_k | type_v |  fa | nopo |            test |                  t/s |
| ------------------------------ | ---------: | ---------: | ---------- | --: | ---------: | ------: | -------: | -----: | -----: | --: | ---: | --------------: | -------------------: |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    0 |           pp256 |         58.94 ± 0.77 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    0 |          pp1024 |        143.12 ± 0.36 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    0 |          pp2048 |        205.77 ± 2.11 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    0 |            tg64 |         13.98 ± 0.08 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |           pp256 |        110.21 ± 0.53 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |          pp1024 |        144.73 ± 0.51 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |          pp2048 |        152.62 ± 0.64 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |    1 |            tg64 |         13.22 ± 0.25 |

build: 78a8ae14b (11868)
