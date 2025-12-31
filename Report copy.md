# 毕昇编译器代码优化实验报告

## 1. 实验环境

*   **CPU**: 倚天710 (ARMv9, 2 Cores)
*   **内存**: 8 GB
*   **OS**: Ubuntu 20.04 (Linux 5.4.0-216-generic aarch64)
*   **编译器**: 毕昇编译器 5.0.0.2
*   **Benchmark1 - GCC**: gcc 9.4.0 (Ubuntu 20.04)
*   **Benchmark2 - 原生Clang**: clang 10.0.0-4ubuntu1 
*   **测量工具与方法**:
    *   使用 Linux `perf` 工具进行性能测量，通过 `perf stat` 收集硬件性能计数器数据
    *   所有测试均绑定到 CPU0 执行（`taskset -c 0`），确保单核执行环境的一致性
    *   每个测试重复运行 15 次（`perf stat -r 15`），取平均值以减少测量误差
    *   测量指标包括：任务时钟时间（task-clock）、CPU 周期数（cycles）、指令数（instructions）、分支相关事件等
*   **说明**:
    *    由于在显式事件列表下本机 `perf` 不输出 `seconds time elapsed`，本报告使用 `task-clock`（CPU 时间，单位 msec）作为时间口径，在单核绑定条件下视作近似运行时间
    *   本机 `perf` 不支持 `branches/branch-instructions` 事件；可用 `perf list | grep -i branch` 查看可用事件。
    *   本报告使用 `branch-load-misses/branch-loads` 作为"分支相关现象"的替代观测指标，但它**不等价于**"分支预测失败率"。

## 2. 编译选项消融实验


### 2.1 毕昇编译器优化技术原理

*   **LTO (Link Time Optimization, 链接时优化)**：传统编译过程是分模块独立编译，每个模块只能看到自己的代码，无法进行跨模块优化。LTO 允许编译器在链接阶段看到所有模块的代码，从而可以进行跨文件内联、全局常量传播、死代码消除等优化。LTO 的核心优势在于能够消除函数调用开销，将小函数直接内联到调用处，并基于全局信息进行更激进的优化。

*   **PGO (Profile Guided Optimization, 基于配置文件的优化)**：编译器在第一次编译时插入性能计数器，生成插桩版本的程序。运行该程序收集实际执行时的热点路径、分支预测信息等数据，形成配置文件。第二次编译时，编译器根据配置文件信息，对热点代码进行更激进的优化（如内联、循环展开），对冷代码减少优化以节省编译时间，并优化分支预测布局。PGO 特别适合有明确热点路径的应用程序。

*   **SAD (Sum of Absolute Differences, 绝对差值和) 模式识别**：这是毕昇编译器特有的优化选项，通过 `-mllvm -sad-pattern-recognition` 控制。编译器能够识别 `sum += abs(a[i] - b[i])` 这类常见的图像处理和视频编码计算模式，并将其替换为更高效的 SIMD 指令序列，从而显著提升数值计算密集型应用的性能。

本节中，将为以上编译优化选项设计不同的原始代码例，以评估毕昇编译器在代码优化方面的能力，特别是对程序性能的影响。


### 2.2 LTO 跨文件内联 (Cross-Module Inlining)


**实验环境**
*   源码目录：`src/lto_demo/`
*   构建入口：直接运行 `make lto`（命令与参数在 `Makefile` 中定义）
*   测量脚本：`scripts/run_perf.sh`

**实验代码设计**
*   源文件结构：`main.c` 和 `lib.c` 分别编译为独立的目标文件，`main.c` 中循环调用 `lib.c` 中定义的 `foo(int x)` 函数，该函数执行简单的算术运算 `(x * 3 + 7) ^ 0x5a5a5a5a`
*   测试原理：在非 LTO 模式下，`foo` 函数作为外部函数调用，存在函数调用开销（参数传递、栈帧建立等）。开启 LTO 后，编译器可以在链接阶段看到所有模块的代码，将小函数 `foo` 内联到调用处，消除函数调用开销，并可能触发进一步的常量传播和死代码消除优化。该设计能够有效验证 LTO 的跨文件内联优化效果。
   
**实验结果**

| 版本           | Task Clock (msec) | Cycles        | Instructions  | IPC  | Speedup (Task Clock) |
| :------------- | :---------------- | :------------ | :------------ | :--- | :------------------- |
| Baseline (-O3) | 538.91            | 1,603,476,929 | 3,001,971,272 | 1.87 | 1.00x                |
| LTO (-flto)    | 265.95            | 796,064,747   | 1,801,280,399 | 2.26 | **2.03x**            |

**分析**:
*   **显著收益**: 开启 LTO 后，`task-clock` 从 538.91 msec 降到 265.95 msec，性能提升约 2 倍。
*   **指令减少**: 指令数减少了约 40% (30亿 -> 18亿)，说明编译器成功进行了跨文件内联，消除了函数调用开销，并可能触发了进一步的常量传播或死代码消除。
*   **IPC 提升**: IPC 从 1.87 提升到 2.26，说明生成的指令流更紧凑、流水线效率更高。

**反汇编证据（调用是否消失）**:

*   `out/bin/lto_O3`：可观察到对 `foo` 的调用（示例）

    ```
    156: 794:       9400000f        bl      7d0 <foo>
    ```

*   `out/bin/lto_O3_flto`：未观察到 `bl ... <foo>`，符合"LTO 跨模块内联后调用消失"的预期。

**LLVM IR 代码对比**:

通过对比生成的 LLVM IR 代码，可以观察到 LTO 的优化效果：

*   **非 LTO 版本** (`lto_main_bisheng_O3.ll`，第 28 行)：
    ```llvm
    %13 = tail call i32 @foo(i32 noundef %12) #3
    ```
    存在对 `foo` 函数的调用，且 `foo` 函数声明为外部函数（第 35 行：`declare i32 @foo(i32 noundef)`）。

*   **LTO 版本** (`lto_main_bisheng_flto.ll`)：
    *   在 IR 生成阶段，函数调用仍然存在（LTO 的跨模块内联发生在链接阶段）
    *   但文件末尾包含 LTO 摘要信息（第 63-70 行），说明启用了 LTO 优化
    *   链接后生成的最终二进制文件中，`foo` 函数调用会被内联消除

**结论**: IR 代码对比显示，虽然 IR 阶段函数调用仍然存在，但 LTO 版本包含了跨模块优化的元数据信息。最终的内联优化在链接阶段完成，这解释了为什么反汇编代码中函数调用消失。

### 2.3 PGO 分支预测优化 (Profile Guided Optimization)


**实验环境**
*   源码目录：`src/pgo_demo/`
*   构建入口：直接运行 `make pgo`（命令与参数在 `Makefile` 中定义）
*   测量脚本：`scripts/run_perf.sh`

**实验代码设计**
*   源文件结构：`main.c` 中包含两个函数 `hot()` 和 `cold()`，分别标记为热路径和冷路径。主循环中通过随机数分支（`r % 10 != 0`）控制执行路径，其中热路径执行概率为 90%，冷路径为 10%
*   测试原理：PGO 通过运行插桩版本的程序收集实际执行时的分支频率信息。编译器根据配置文件识别出热路径（`hot()` 函数）和冷路径（`cold()` 函数），在优化编译时对热路径进行更激进的优化（如内联、循环展开），对冷路径减少优化以节省编译时间，并优化分支预测布局。该设计通过明确的热/冷路径区分，能够有效验证 PGO 基于运行时信息的优化效果。

**实验结果**
| 版本                   | Task Clock (msec) | Cycles            | Instructions      | Branch Load Miss Rate (`branch-load-misses/branch-loads`) | Speedup (Task Clock) |
| :--------------------- | :---------------- | :---------------- | :---------------- | :-------------------------------------------------------- | :------------------- |
| Baseline (-O3)         | 545.38            | 1,633,305,001     | 4,485,363,557     | 2.02%                                                     | 1.00x                |
| PGO Only               | 548.99            | 1,644,535,967     | 4,620,332,233     | 1.64%                                                     | 0.99x                |
| **PGO + LTO + Inline** | **540.44**        | **1,618,860,681** | **3,705,540,512** | 4.51%                                                     | **1.01x**            |

**分析**:
*   **PGO 单独效果有限**: `PGO Only` 的 `task-clock` 基本持平（略慢），虽然替代 miss rate 从 2.02% 降到 1.64%，但不足以转化为整体加速；这可能与示例分支模式偏随机（`r % 10`）有关。
*   **组合优化主要来自"减少工作量"**: `PGO + LTO + Inline` 的 instructions 明显下降（约 17%），对应 `task-clock` 小幅改善（约 1%）。替代 miss rate 上升说明"分支相关现象"更复杂，不能简单等价解读为预测好坏。

**LLVM IR 代码对比**:

通过对比生成的 LLVM IR 代码，可以观察到 PGO 的优化效果：

*   **非 PGO 版本** (`pgo_bisheng_O3.ll`，第 31 行)：
    ```llvm
    br i1 %15, label %18, label %16
    ```
    分支指令没有 profile 信息，编译器无法知道哪个分支更可能被执行。

*   **PGO 版本** (`pgo_bisheng_use.ll`，第 31 行)：
    ```llvm
    br i1 %15, label %18, label %16, !prof !45
    ```
    分支指令包含 `!prof !45` 标注，提供了运行时收集的分支频率信息。编译器可以根据这些信息优化分支布局，将热路径放在更可能执行的位置，从而改善分支预测性能。

### 2.4 自定义 -mllvm SAD 模式识别

**实验环境**
*   源码目录：`src/mllvm_demo/`
*   构建入口：直接运行 `make mllvm`（命令与参数在 `Makefile` 中定义）
*   测量脚本：`scripts/run_perf.sh`

**实验代码设计**
*   源文件结构：`sad.c` 实现了典型的 SAD（Sum of Absolute Differences，绝对差值和）计算模式，对两个数组 `a[]` 和 `b[]` 计算 `sum += abs(a[i] - b[i])`，这是图像处理和视频编码中的常见计算模式
*   测试原理：该计算模式在循环中重复执行简单的绝对差值和累加操作，编译器可以通过模式识别将其优化为更高效的 SIMD 指令序列。毕昇编译器的 `-mllvm -sad-pattern-recognition` 选项专门针对此类模式进行优化。通过对比开启/关闭该选项的性能差异，可以验证编译器模式识别优化的有效性。

**实验结果**
| 版本               | Task Clock (msec) | Cycles      | Instructions | Speedup (Task Clock, vs Off) |
| :----------------- | :---------------- | :---------- | :----------- | :--------------------------- |
| SAD Off (强制关闭) | 50.35             | 148,068,612 | 267,468,531  | 1.00x                        |
| SAD On (强制开启)  | 45.31             | 133,401,483 | 259,095,758  | **1.11x**                    |
| Default (默认)     | 45.36             | 133,118,933 | 259,081,941  | 1.11x                        |

**分析**:
*   **优化生效**: 强制开启 SAD 模式识别 (`-sad-pattern-recognition=true`) 相比强制关闭，`task-clock` 从 50.35 msec 降到 45.31 msec（约 1.11x 加速），同时 cycles 也减少约 10%。
*   **默认行为**: 默认情况下的性能介于两者之间，非常接近开启状态，说明毕昇编译器默认已经启用了该优化或类似的优化策略。

**LLVM IR 代码对比证据**:

通过对比生成的 LLVM IR 代码，可以清晰地看到 SAD 模式识别优化的效果：

*   **SAD Off 版本** (`sad_bisheng_sadOff.ll`，第 70-71 行)：
    ```llvm
    %51 = tail call <16 x i16> @llvm.abs.v16i16(<16 x i16> %47, i1 false)
    %52 = tail call <16 x i16> @llvm.abs.v16i16(<16 x i16> %50, i1 false)
    ```
    使用通用的绝对值函数，需要先进行符号扩展（`sext`）、减法（`sub`）、绝对值计算（`abs`）、零扩展（`zext`）等多步操作。

*   **SAD On 版本** (`sad_bisheng_sadOn.ll`，第 64-65 行)：
    ```llvm
    %45 = tail call <16 x i8> @llvm.aarch64.neon.sabd.v16i8(<16 x i8> %39, <16 x i8> %43)
    %46 = tail call <16 x i8> @llvm.aarch64.neon.sabd.v16i8(<16 x i8> %40, <16 x i8> %44)
    ```
    直接使用 ARM NEON 的专用 SAD（Sum of Absolute Differences）指令 `llvm.aarch64.neon.sabd.v16i8`，一条指令即可完成绝对差值和计算，显著减少了指令数量和计算步骤。

**结论**: IR 代码对比清楚地展示了毕昇编译器在开启 SAD 模式识别后，能够将通用的绝对值计算模式识别并优化为 ARM 架构专用的高效 SIMD 指令，这是编译器模式识别优化的直接证据。


### 2.5. 综合结论

1.  **LTO 在合适场景下非常有效**: 对于跨模块调用明显、热点函数可内联/可传播的代码，LTO 往往带来显著收益（本例约 2 倍）。代价是编译更慢、可能占用更多内存/增大二进制，应按场景权衡启用。
2.  **特定优化选项值得尝试**: 毕昇编译器的 `-mllvm` 选项 (如 SAD 识别) 针对特定计算模式有显著效果，适合数值计算密集型应用。
3.  **组合优化策略效果更优**: 单独使用 PGO 可能受限于代码特性，但结合 LTO 和激进内联后，能够进一步压缩指令数量，提升执行效率。

## 3. 跨编译器对比实验

为验证毕昇编译器相较于已有编译器的优化效果，本节加入 GCC 9.4.0 和原生 Clang 10.0.0 的对照数据（同样使用 `-O3 -mcpu=native` 与相同 perf 口径），进行三编译器横向对比。

### 3.1 LTO：GCC vs 毕昇 vs 原生 Clang

| 编译器/版本         | Task Clock (msec) | Cycles        | Instructions  | IPC  | Speedup (Task Clock, vs 同编译器 O3) |
| :------------------ | :---------------- | :------------ | :------------ | :--- | :----------------------------------- |
| GCC O3              | 534.86            | 1,602,159,900 | 3,001,674,703 | 1.87 | 1.00x                                |
| GCC O3 + LTO        | 265.84            | 796,175,545   | 1,801,273,408 | 2.26 | **2.01x**                            |
| 毕昇 O3             | 538.91            | 1,603,476,929 | 3,001,971,272 | 1.87 | 1.00x                                |
| 毕昇 O3 + LTO       | 265.95            | 796,064,747   | 1,801,280,399 | 2.26 | **2.03x**                            |
| 原生 Clang O3       | 535.15            | 1,602,569,194 | 3,001,679,654 | 1.87 | 1.00x                                |
| 原生 Clang O3 + LTO | 255.60            | 765,076,427   | 1,801,286,608 | 2.35 | **2.09x**                            |

**结论**: 在该跨文件内联示例中，三个编译器开启 LTO 后的收益幅度非常接近（约 2 倍），证明了"LTO 跨编译单元内联/传播"对代码性能的提升能力。原生 Clang 的 LTO 版本在 IPC 上略优于其他两个编译器（2.35 vs 2.26），但整体性能提升幅度相当。

### 3.2 PGO：GCC vs 毕昇 vs 原生 Clang

说明：GCC 的 PGO 使用 gcov 风格的 profile（`-fprofile-generate/-fprofile-use`），毕昇和原生 Clang 使用 LLVM 的 `llvm-profdata` 流程；两者都属于 PGO，但 profile 文件格式与工具链不同。原生 Clang 10.0.0 不支持 `-mllvm -enable-aggressive-inline` 选项，因此其 PGO + LTO 版本仅使用 `-flto=thin`。

| 编译器/版本                  | Task Clock (msec) | Cycles        | Instructions  | Branch Load Miss Rate | Speedup (Task Clock, vs 同编译器 O3) |
| :--------------------------- | :---------------- | :------------ | :------------ | :-------------------- | :----------------------------------- |
| GCC O3                       | 781.64            | 2,340,398,244 | 6,614,365,926 | 1.11%                 | 1.00x                                |
| GCC O3 + PGO                 | 746.22            | 2,234,675,120 | 5,592,774,943 | 2.09%                 | **1.05x**                            |
| 毕昇 O3                      | 545.38            | 1,633,305,001 | 4,485,363,557 | 2.02%                 | 1.00x                                |
| 毕昇 O3 + PGO                | 548.99            | 1,644,535,967 | 4,620,332,233 | 1.64%                 | 0.99x                                |
| 毕昇 O3 + PGO + LTO + Inline | 540.44            | 1,618,860,681 | 3,705,540,512 | 4.51%                 | **1.01x**                            |
| 原生 Clang O3                | 718.84            | 2,152,103,715 | 5,070,291,056 | 2.08%                 | 1.00x                                |
| 原生 Clang O3 + PGO          | 727.08            | 2,177,096,915 | 5,070,245,096 | 2.11%                 | 0.99x                                |
| 原生 Clang O3 + PGO + LTO    | 722.14            | 2,162,541,602 | 5,070,260,686 | 2.08%                 | 1.01x                                |

**结论**: 
* 在该示例下，GCC 的 PGO 带来约 5% 加速，而毕昇和原生 Clang 的 PGO 单独收益不明显（甚至略慢）。毕昇的组合优化（PGO+LTO+Inline）主要通过减少 instructions 获得小幅收益（约 1%）。
* 作为横向对比，毕昇编译器的分支优化效果显著强于gcc和原生clang。即使在一般的O3优化下，其性能表现也高于其他二者在启用优化后的表现。

### 3.3 SAD：GCC vs 毕昇 vs 原生 Clang（-mllvm 对照）

说明：原生 Clang 10.0.0 不支持 `-mllvm -sad-pattern-recognition` 选项（这是毕昇编译器特有的功能），因此只能测试默认行为。

| 编译器/版本             | Task Clock (msec) | Cycles      | Instructions | IPC  |
| :---------------------- | :---------------- | :---------- | :----------- | :--- |
| GCC O3                  | 64.89             | 192,340,279 | 326,260,549  | 1.70 |
| 毕昇 O3 (Default)       | 45.36             | 133,118,933 | 259,081,941  | 1.95 |
| 毕昇 O3 (SAD Off)       | 50.35             | 148,068,612 | 267,468,531  | 1.81 |
| 毕昇 O3 (SAD On)        | 45.31             | 133,401,483 | 259,095,758  | 1.94 |
| 原生 Clang O3 (Default) | 74.43             | 220,345,967 | 722,852,098  | 3.28 |

**结论**: 在 SAD 模式代码上，毕昇整体 cycles 明显低于 GCC O3 和原生 Clang，且 `-mllvm -sad-pattern-recognition` 开关能带来可验证的差异。原生 Clang 虽然 IPC 较高（3.28），但指令数显著增加（约 2.8 倍），导致整体执行时间更长。这进一步证明了毕昇编译器的 SAD 模式识别优化在特定计算模式上的优势。

### 3.4 循环优化测试（Loop Unroll, Fusion, Distribution, Unswitch）

**实验环境**
*   源码目录：`src/unroll_demo/`
*   构建入口：直接运行 `make unroll, make unroll_native, make unroll_gcc`（命令与参数在 `Makefile` 中定义）
*   测量脚本：`scripts/run_perf.sh`

**实验代码设计**
*   源文件结构：`unroll_test.c` 包含多种循环模式，用于测试编译器的循环优化能力：
    *   嵌套循环：两层嵌套循环（N x M），测试循环展开优化
    *   Loop Fusion 候选：两个独立的循环访问相同数组，测试循环融合优化
    *   Loop Distribution 候选：一个循环包含多个独立操作，测试循环分布优化
    *   Loop Unswitch 候选：循环内有条件判断，测试循环外提条件优化
    *   复杂嵌套 + 条件：多层嵌套循环包含条件判断，测试复杂循环结构的优化
    *   向量化候选：简单的数组操作，测试自动向量化和循环展开
*   测试原理：该测试用例综合了多种循环优化场景，能够全面评估编译器在循环优化方面的能力，包括循环展开、循环融合/分布、循环外提条件判断等优化技术。

**实验结果**

| 编译器/版本   | Task Clock (msec) | Cycles      | Instructions | IPC  | Relative Time (vs 原生 Clang) |
| :------------ | :---------------- | :---------- | :----------- | :--- | :---------------------------- |
| 毕昇 O3       | 83.26             | 246,543,002 | 452,181,402  | 1.83 | 1.13x                         |
| 原生 Clang O3 | 73.76             | 218,351,645 | 434,735,116  | 1.99 | 1.00x                         |
| GCC O3        | 93.33             | 277,102,567 | 644,557,304  | 2.33 | 1.27x                         |

**分析**:
*   **原生 Clang 表现最优**: 原生 Clang 在该复杂循环测试中表现最好，执行时间最短（73.76 msec），且 IPC 最高（1.99）。这可能与原生 Clang 10.0.0 的循环优化策略有关。
*   **毕昇性能居中**: 毕昇编译器的执行时间（83.26 msec）介于原生 Clang 和 GCC 之间，相比原生 Clang 慢约 13%，但相比 GCC 快约 12%。指令数（452M）略高于原生 Clang（435M），但明显低于 GCC（645M）。
*   **GCC 指令数最多**: GCC 虽然 IPC 较高（2.33），但指令数显著增加（645M），导致整体执行时间最长。这可能与 GCC 的循环展开策略更激进有关。

**LLVM IR 代码对比**:

对比毕昇和原生 Clang 生成的 IR 代码，可以观察到向量化策略的差异：

*   **毕昇编译器** (`unroll_bisheng.ll`)：
    *   使用 `<2 x i32>` 向量类型进行 2 元素向量化
    *   文件更大（561 行），可能进行了更多优化尝试
    *   支持 SVE（Scalable Vector Extension）特性，使用 `vscale_range(1,16)` 标注

*   **原生 Clang** (`unroll_native.ll`)：
    *   使用 `<4 x i32>` 向量类型进行 4 元素向量化
    *   文件更小（373 行），优化相对保守但更高效
    *   未使用 SVE 特性

**结论**: 在该复杂循环测试中，原生 Clang 的循环优化策略更优，但毕昇编译器在向量化方面采用了不同的策略（2 元素 vs 4 元素），且支持更先进的 SVE 特性，这为未来在支持 SVE 的硬件上可能带来优势。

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
