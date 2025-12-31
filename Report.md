# 毕昇编译器代码优化实验报告

## 1. 实验环境

*   **CPU**: 倚天710 (ARMv9, 2 Cores)
*   **内存**: 8 GB
*   **OS**: Ubuntu 20.04 (Linux 5.4.0-216-generic aarch64)
*   **编译器**: 毕昇编译器 5.0.0.2
*   **GCC**: gcc 9.4.0 (Ubuntu 20.04)
*   **测量工具**: `perf stat -r 15` (绑定 CPU0)
*   **说明**:
    *   本机 `perf` 不支持 `branches/branch-instructions` 事件；可用 `perf list | grep -i branch` 查看可用事件。
    *   本报告使用 `branch-load-misses/branch-loads` 作为“分支相关现象”的替代观测指标，但它**不等价于**“分支预测失败率”。

## 2. 实验方法与数据

**可复现口径（统一适用于所有实验）**

*   源码目录：`src/lto_demo/`、`src/pgo_demo/`、`src/mllvm_demo/`
*   构建入口：直接运行 `make lto / make pgo / make mllvm / make gcc`（命令与参数在 `Makefile` 中定义）
*   测量脚本：`scripts/run_perf.sh`，固定 CPU0：`taskset -c 0`
*   重复次数：`perf stat -r 15`（可通过环境变量 `REPEAT` 覆盖）
*   时间指标：由于在显式 `-e` 事件列表下本机 `perf` 不输出 `seconds time elapsed`，本报告用 `task-clock`（CPU 时间，单位 msec）作为时间口径，并在单核绑定条件下视作近似运行时间；speedup 优先按 `task-clock` 计算，cycles/IPC 用于解释原因。

### 2.1 LTO 跨文件内联 (Cross-Module Inlining)

| 版本 | Task Clock (msec) | Cycles | Instructions | IPC | Speedup (Task Clock) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Baseline (-O3) | 538.91 | 1,603,476,929 | 3,001,971,272 | 1.87 | 1.00x |
| LTO (-flto) | 265.95 | 796,064,747 | 1,801,280,399 | 2.26 | **2.03x** |

**分析**:
*   **显著收益**: 开启 LTO 后，`task-clock` 从 538.91 msec 降到 265.95 msec，性能提升约 2 倍。
*   **指令减少**: 指令数减少了约 40% (30亿 -> 18亿)，说明编译器成功进行了跨文件内联，消除了函数调用开销，并可能触发了进一步的常量传播或死代码消除。
*   **IPC 提升**: IPC 从 1.87 提升到 2.26，说明生成的指令流更紧凑、流水线效率更高。

**反汇编证据（调用是否消失）**:

*   `out/bin/lto_O3`：可观察到对 `foo` 的调用（示例）

    ```
    156: 794:       9400000f        bl      7d0 <foo>
    ```

*   `out/bin/lto_O3_flto`：未观察到 `bl ... <foo>`，符合“LTO 跨模块内联后调用消失”的预期。

### 2.2 PGO 分支预测优化 (Profile Guided Optimization)

| 版本 | Task Clock (msec) | Cycles | Instructions | Branch Load Miss Rate (`branch-load-misses/branch-loads`) | Speedup (Task Clock) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Baseline (-O3) | 545.38 | 1,633,305,001 | 4,485,363,557 | 2.02% | 1.00x |
| PGO Only | 548.99 | 1,644,535,967 | 4,620,332,233 | 1.64% | 0.99x |
| **PGO + LTO + Inline** | **540.44** | **1,618,860,681** | **3,705,540,512** | 4.51% | **1.01x** |

**分析**:
*   **口径说明**: 由于本机 `perf` 不支持 `branches/branch-instructions`，本节用 `branch-load-misses/branch-loads` 作为替代观测指标；该指标与“分支预测失败率”并不等价，因此这里更侧重结合 `task-clock/cycles/instructions` 做解释。
*   **PGO 单独效果有限**: `PGO Only` 的 `task-clock` 基本持平（略慢），虽然替代 miss rate 从 2.02% 降到 1.64%，但不足以转化为整体加速；这可能与示例分支模式偏随机（`r % 10`）有关。
*   **组合优化主要来自“减少工作量”**: `PGO + LTO + Inline` 的 instructions 明显下降（约 17%），对应 `task-clock` 小幅改善（约 1%）。替代 miss rate 上升说明“分支相关现象”更复杂，不能简单等价解读为预测好坏。

### 2.3 自定义 -mllvm SAD 模式识别

| 版本 | Task Clock (msec) | Cycles | Instructions | Speedup (Task Clock, vs Off) |
| :--- | :--- | :--- | :--- | :--- |
| SAD Off (强制关闭) | 50.35 | 148,068,612 | 267,468,531 | 1.00x |
| SAD On (强制开启) | 45.31 | 133,401,483 | 259,095,758 | **1.11x** |
| Default (默认) | 45.36 | 133,118,933 | 259,081,941 | 1.11x |

**分析**:
*   **优化生效**: 强制开启 SAD 模式识别 (`-sad-pattern-recognition=true`) 相比强制关闭，`task-clock` 从 50.35 msec 降到 45.31 msec（约 1.11x 加速），同时 cycles 也减少约 10%。
*   **默认行为**: 默认情况下的性能介于两者之间，非常接近开启状态，说明毕昇编译器默认已经启用了该优化或类似的优化策略。
*   **原理**: 编译器识别到了 `sum += abs(a[i] - b[i])` 的计算模式，并将其替换为更高效的指令序列 (如 SIMD 指令)，从而减少了循环内的开销。

## 3. 结论

1.  **LTO 在合适场景下非常有效**: 对于跨模块调用明显、热点函数可内联/可传播的代码，LTO 往往带来显著收益（本例约 2 倍）。代价是编译更慢、可能占用更多内存/增大二进制，应按场景权衡启用。
2.  **特定优化选项值得尝试**: 毕昇编译器的 `-mllvm` 选项 (如 SAD 识别) 针对特定计算模式有显著效果，适合数值计算密集型应用。
3.  **组合拳威力更大**: 单独使用 PGO 可能受限于代码特性，但结合 LTO 和激进内联后，能进一步压缩指令数量，提升执行效率。

## 4. GCC 对比实验

为验证“毕昇(LLVM/Clang 系)优化效果”并非偶然，本节加入 GCC 9.4.0 的对照数据（同样使用 `-O3 -mcpu=native` 与相同 perf 口径）。

### 4.1 LTO：GCC vs 毕昇

| 编译器/版本 | Task Clock (msec) | Cycles | Instructions | IPC | Speedup (Task Clock, vs 同编译器 O3) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| GCC O3 | 534.86 | 1,602,159,900 | 3,001,674,703 | 1.87 | 1.00x |
| GCC O3 + LTO | 265.84 | 796,175,545 | 1,801,273,408 | 2.26 | **2.01x** |
| 毕昇 O3 | 538.91 | 1,603,476,929 | 3,001,971,272 | 1.87 | 1.00x |
| 毕昇 O3 + LTO | 265.95 | 796,064,747 | 1,801,280,399 | 2.26 | **2.03x** |

**结论**: 在该跨文件内联示例中，GCC 与毕昇开启 LTO 后的收益幅度非常接近，说明该示例主要验证的是“LTO 能跨编译单元内联/传播”的通用原理。

### 4.2 PGO：GCC vs 毕昇

说明：GCC 的 PGO 使用 gcov 风格的 profile（`-fprofile-generate/-fprofile-use`），毕昇示例使用 LLVM 的 `llvm-profdata` 流程；两者都属于 PGO，但 profile 文件格式与工具链不同。

| 编译器/版本 | Task Clock (msec) | Cycles | Instructions | Branch Load Miss Rate | Speedup (Task Clock, vs 同编译器 O3) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| GCC O3 | 781.64 | 2,340,398,244 | 6,614,365,926 | 1.11% | 1.00x |
| GCC O3 + PGO | 746.22 | 2,234,675,120 | 5,592,774,943 | 2.09% | **1.05x** |
| 毕昇 O3 | 545.38 | 1,633,305,001 | 4,485,363,557 | 2.02% | 1.00x |
| 毕昇 O3 + PGO | 548.99 | 1,644,535,967 | 4,620,332,233 | 1.64% | 0.99x |
| 毕昇 O3 + PGO + LTO + Inline | 540.44 | 1,618,860,681 | 3,705,540,512 | 4.51% | **1.01x** |

**结论**: 在该示例下，GCC 的 PGO 带来约 5% 加速，而毕昇的 PGO 单独收益不明显；毕昇的组合优化（PGO+LTO+Inline）主要通过减少 instructions 获得小幅收益。

### 4.3 SAD：GCC vs 毕昇（-mllvm 对照）

| 编译器/版本 | Task Clock (msec) | Cycles | Instructions | IPC |
| :--- | :--- | :--- | :--- | :--- |
| GCC O3 | 64.89 | 192,340,279 | 326,260,549 | 1.70 |
| 毕昇 O3 (Default) | 45.36 | 133,118,933 | 259,081,941 | 1.95 |
| 毕昇 O3 (SAD Off) | 50.35 | 148,068,612 | 267,468,531 | 1.81 |
| 毕昇 O3 (SAD On) | 45.31 | 133,401,483 | 259,095,758 | 1.94 |

**结论**: 在 SAD 模式代码上，毕昇整体 cycles 明显低于 GCC O3，且 `-mllvm -sad-pattern-recognition` 开关能带来可验证的差异。

## 附录 A：可复现命令（可直接复制执行）

> 说明：以下命令默认在工程根目录执行。数据输出在 `out/logs/*.perf.csv`。

### A.1 一键运行

```bash
# 运行毕昇三组实验（LTO / PGO / -mllvm）
make all

# 运行 GCC 对照实验
make gcc
```

### A.2 单独运行与参数

```bash
# 指定重复次数（默认 15）
REPEAT=15 make lto
REPEAT=15 make pgo
REPEAT=15 make mllvm
REPEAT=15 make gcc
```

### A.3 关键编译命令（与 Makefile 一致）

LTO（毕昇）

```bash
clang -O3 -mcpu=native src/lto_demo/main.c src/lto_demo/lib.c -o out/bin/lto_O3
clang -O3 -mcpu=native -flto src/lto_demo/main.c src/lto_demo/lib.c -o out/bin/lto_O3_flto
```

PGO（毕昇，LLVM profile）

```bash
clang -O3 -mcpu=native -fprofile-generate src/pgo_demo/main.c -o out/bin/pgo_gen
LLVM_PROFILE_FILE="out/profraw/pgo_%p.profraw" out/bin/pgo_gen >/dev/null
llvm-profdata merge out/profraw/pgo_*.profraw -o out/profdata/pgo.profdata
clang -O3 -mcpu=native -fprofile-use=out/profdata/pgo.profdata src/pgo_demo/main.c -o out/bin/pgo_use
```

PGO + LTO + aggressive inline（毕昇，严格匹配 profile flags）

```bash
clang -O3 -mcpu=native -flto=thin -mllvm -enable-aggressive-inline -fprofile-generate src/pgo_demo/main.c -o out/bin/pgo_gen_opt
LLVM_PROFILE_FILE="out/profraw/pgo_opt_%p.profraw" out/bin/pgo_gen_opt >/dev/null
llvm-profdata merge out/profraw/pgo_opt_*.profraw -o out/profdata/pgo_opt.profdata
clang -O3 -mcpu=native -flto=thin -mllvm -enable-aggressive-inline -fprofile-use=out/profdata/pgo_opt.profdata src/pgo_demo/main.c -o out/bin/pgo_use_opt
```

SAD（毕昇 `-mllvm`）

```bash
clang -O3 -mcpu=native src/mllvm_demo/sad.c -o out/bin/sad_default
clang -O3 -mcpu=native -mllvm -sad-pattern-recognition=false src/mllvm_demo/sad.c -o out/bin/sad_sadOff
clang -O3 -mcpu=native -mllvm -sad-pattern-recognition=true  src/mllvm_demo/sad.c -o out/bin/sad_sadOn
```

PGO（GCC，gcov profile，注意与 LLVM profile 不同）

```bash
gcc -O3 -mcpu=native -fprofile-generate=out/gccprof src/pgo_demo/main.c -o out/bin/pgo_gen_gcc
out/bin/pgo_gen_gcc >/dev/null
gcc -O3 -mcpu=native -fprofile-use=out/gccprof -fprofile-correction src/pgo_demo/main.c -o out/bin/pgo_use_gcc
```
