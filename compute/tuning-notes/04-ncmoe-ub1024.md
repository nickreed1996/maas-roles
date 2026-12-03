ggml_vulkan: Found 1 Vulkan devices:
ggml_vulkan: 0 = AMD Radeon VII (RADV VEGA20) (radv) | uma: 0 | fp16: 1 | bf16: 0 | fp4: 0 | warp size: 64 | shared memory: 65536 | int dot: 0 | matrix cores: none
| model                          |       size |     params | backend    | ngl |  n_cpu_moe | threads | n_batch | n_ubatch | type_k | type_v |  fa |            test |                  t/s |
| ------------------------------ | ---------: | ---------: | ---------- | --: | ---------: | ------: | ------: | -------: | -----: | -----: | --: | --------------: | -------------------: |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |           pp256 |         59.20 ± 0.76 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |          pp2048 |        147.20 ± 0.47 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         44 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |            tg64 |         13.56 ± 0.10 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         41 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |           pp256 |         57.12 ± 3.69 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         41 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |          pp2048 |        153.45 ± 0.11 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         41 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |            tg64 |         14.56 ± 0.22 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         38 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |           pp256 |         30.93 ± 0.40 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         38 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |          pp2048 |         51.81 ± 0.26 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         38 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |            tg64 |         10.48 ± 0.04 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         35 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |           pp256 |         30.82 ± 0.38 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         35 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |          pp2048 |         52.23 ± 0.03 |
| qwen4exp A3B IQ4_XS - 4.25 bpw |  87.24 GiB |   176.94 B | Vulkan     |  99 |         35 |      48 |    4096 |     1024 |   q8_0 |   q8_0 |   1 |            tg64 |          8.88 ± 0.05 |

build: 78a8ae14b (11868)
