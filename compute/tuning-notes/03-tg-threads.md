ggml_vulkan: Found 1 Vulkan devices:
ggml_vulkan: 0 = AMD Radeon VII (RADV VEGA20) (radv) | uma: 0 | fp16: 1 | bf16: 0 | fp4: 0 | warp size: 64 | shared memory: 65536 | int dot: 0 | matrix cores: none
| model                          |       size |     params | backend    | ngl |  n_cpu_moe | threads | n_batch | n_ubatch | type_k | type_v |  fa |            test |                  t/s |
| ------------------------------ | ---------: | ---------: | ---------- | --: | ---------: | ------: | ------: | -------: | -----: | -----: | --: | --------------: | -------------------: |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      16 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |            tg64 |         12.29 ± 0.04 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      24 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |            tg64 |         13.26 ± 0.17 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      32 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |            tg64 |         13.50 ± 0.16 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      48 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |            tg64 |         13.58 ± 0.06 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      64 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |            tg64 |         13.54 ± 0.22 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      96 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |            tg64 |         12.77 ± 0.10 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |     128 |    4096 |     4096 |   q8_0 |   q8_0 |   1 |            tg64 |          7.26 ± 0.71 |

build: 78a8ae14b (11868)
