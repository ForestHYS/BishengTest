CC := clang
NATIVE_CLANG := /usr/bin/clang
NATIVE_PROFDATA := /usr/bin/llvm-profdata-10
GCC := gcc

CFLAGS := -O3 -mcpu=native
GCCFLAGS := -O3 -mcpu=native
PGO_OPT_FLAGS := -flto=thin -mllvm -enable-aggressive-inline
NATIVE_PGO_OPT_FLAGS := -flto=thin
OUT_DIR := out
BIN_DIR := $(OUT_DIR)/bin
PROF_RAW_DIR := $(OUT_DIR)/profraw
PROF_DATA_DIR := $(OUT_DIR)/profdata
LOG_DIR := $(OUT_DIR)/logs
IR_DIR := $(OUT_DIR)/ir

.PHONY: all clean lto pgo mllvm unroll gcc native_clang ir dirs

all: lto pgo mllvm unroll

# Run GCC comparison experiments (baseline / LTO / PGO where applicable)
gcc: dirs
	@echo "=== Running GCC Comparison ==="
	$(MAKE) lto_gcc
	$(MAKE) pgo_gcc
	$(MAKE) mllvm_gcc
	$(MAKE) unroll_gcc

dirs:
	mkdir -p $(BIN_DIR) $(PROF_RAW_DIR) $(PROF_DATA_DIR) $(LOG_DIR) $(IR_DIR)

# --- LTO Demo ---
lto: dirs
	@echo "=== Running LTO Demo ==="
	# Baseline: No LTO
	$(CC) $(CFLAGS) src/lto_demo/main.c src/lto_demo/lib.c -o $(BIN_DIR)/lto_O3
	# LTO: -flto
	$(CC) $(CFLAGS) -flto src/lto_demo/main.c src/lto_demo/lib.c -o $(BIN_DIR)/lto_O3_flto
	
	@echo "Measuring Baseline..."
	./scripts/run_perf.sh $(BIN_DIR)/lto_O3
	@echo "Measuring LTO..."
	./scripts/run_perf.sh $(BIN_DIR)/lto_O3_flto

# Native Clang LTO comparison
lto_native: dirs
	@echo "=== LTO Demo (Native Clang) ==="
	# Baseline: No LTO
	$(NATIVE_CLANG) $(CFLAGS) src/lto_demo/main.c src/lto_demo/lib.c -o $(BIN_DIR)/lto_O3_native
	# LTO: -flto
	$(NATIVE_CLANG) $(CFLAGS) -flto src/lto_demo/main.c src/lto_demo/lib.c -o $(BIN_DIR)/lto_O3_flto_native
	
	@echo "Measuring Native Clang Baseline..."
	./scripts/run_perf.sh $(BIN_DIR)/lto_O3_native
	@echo "Measuring Native Clang LTO..."
	./scripts/run_perf.sh $(BIN_DIR)/lto_O3_flto_native

# GCC LTO comparison
lto_gcc: dirs
	@echo "=== LTO Demo (GCC) ==="
	$(GCC) $(GCCFLAGS) src/lto_demo/main.c src/lto_demo/lib.c -o $(BIN_DIR)/lto_O3_gcc
	$(GCC) $(GCCFLAGS) -flto src/lto_demo/main.c src/lto_demo/lib.c -o $(BIN_DIR)/lto_O3_flto_gcc
	@echo "Measuring GCC Baseline..."
	./scripts/run_perf.sh $(BIN_DIR)/lto_O3_gcc
	@echo "Measuring GCC LTO..."
	./scripts/run_perf.sh $(BIN_DIR)/lto_O3_flto_gcc

# --- PGO Demo ---
pgo: dirs
	@echo "=== Running PGO Demo ==="
	# 1. Baseline
	$(CC) $(CFLAGS) src/pgo_demo/main.c -o $(BIN_DIR)/pgo_O3
	@rm -f $(PROF_RAW_DIR)/pgo_*.profraw $(PROF_RAW_DIR)/pgo_opt_*.profraw || true
	
	# 2. PGO Generation
	$(CC) $(CFLAGS) -fprofile-generate src/pgo_demo/main.c -o $(BIN_DIR)/pgo_gen
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_%p.profraw" $(BIN_DIR)/pgo_gen > /dev/null
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_%p.profraw" $(BIN_DIR)/pgo_gen > /dev/null
	
	# 3. Merge Profile
	llvm-profdata merge $(PROF_RAW_DIR)/pgo_*.profraw -o $(PROF_DATA_DIR)/pgo.profdata
	
	# 4. PGO Use
	$(CC) $(CFLAGS) -fprofile-use=$(PROF_DATA_DIR)/pgo.profdata src/pgo_demo/main.c -o $(BIN_DIR)/pgo_use
	
	# 5. PGO + LTO + Aggressive Inline (Advanced, strict)
	#    IMPORTANT: generate/use must use the same flags to avoid profile hash mismatch.
	$(CC) $(CFLAGS) $(PGO_OPT_FLAGS) -fprofile-generate src/pgo_demo/main.c -o $(BIN_DIR)/pgo_gen_opt
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_opt_%p.profraw" $(BIN_DIR)/pgo_gen_opt > /dev/null
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_opt_%p.profraw" $(BIN_DIR)/pgo_gen_opt > /dev/null
	llvm-profdata merge $(PROF_RAW_DIR)/pgo_opt_*.profraw -o $(PROF_DATA_DIR)/pgo_opt.profdata
	$(CC) $(CFLAGS) $(PGO_OPT_FLAGS) -fprofile-use=$(PROF_DATA_DIR)/pgo_opt.profdata src/pgo_demo/main.c -o $(BIN_DIR)/pgo_use_opt

	@echo "Measuring Baseline..."
	./scripts/run_perf.sh $(BIN_DIR)/pgo_O3
	@echo "Measuring PGO..."
	./scripts/run_perf.sh $(BIN_DIR)/pgo_use
	@echo "Measuring PGO + LTO + Inline..."
	./scripts/run_perf.sh $(BIN_DIR)/pgo_use_opt

# Native Clang PGO comparison
pgo_native: dirs
	@echo "=== PGO Demo (Native Clang) ==="
	# 1. Baseline
	$(NATIVE_CLANG) $(CFLAGS) src/pgo_demo/main.c -o $(BIN_DIR)/pgo_O3_native
	@rm -f $(PROF_RAW_DIR)/pgo_native_*.profraw $(PROF_RAW_DIR)/pgo_opt_native_*.profraw || true
	
	# 2. PGO Generation
	$(NATIVE_CLANG) $(CFLAGS) -fprofile-generate src/pgo_demo/main.c -o $(BIN_DIR)/pgo_gen_native
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_native_%p.profraw" $(BIN_DIR)/pgo_gen_native > /dev/null
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_native_%p.profraw" $(BIN_DIR)/pgo_gen_native > /dev/null
	
	# 3. Merge Profile
	$(NATIVE_PROFDATA) merge $(PROF_RAW_DIR)/pgo_native_*.profraw -o $(PROF_DATA_DIR)/pgo_native.profdata
	
	# 4. PGO Use
	$(NATIVE_CLANG) $(CFLAGS) -fprofile-use=$(PROF_DATA_DIR)/pgo_native.profdata src/pgo_demo/main.c -o $(BIN_DIR)/pgo_use_native
	
	# 5. PGO + LTO (Native clang doesn't support -enable-aggressive-inline)
	$(NATIVE_CLANG) $(CFLAGS) $(NATIVE_PGO_OPT_FLAGS) -fprofile-generate src/pgo_demo/main.c -o $(BIN_DIR)/pgo_gen_opt_native
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_opt_native_%p.profraw" $(BIN_DIR)/pgo_gen_opt_native > /dev/null
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_opt_native_%p.profraw" $(BIN_DIR)/pgo_gen_opt_native > /dev/null
	$(NATIVE_PROFDATA) merge $(PROF_RAW_DIR)/pgo_opt_native_*.profraw -o $(PROF_DATA_DIR)/pgo_opt_native.profdata
	$(NATIVE_CLANG) $(CFLAGS) $(NATIVE_PGO_OPT_FLAGS) -fprofile-use=$(PROF_DATA_DIR)/pgo_opt_native.profdata src/pgo_demo/main.c -o $(BIN_DIR)/pgo_use_opt_native

	@echo "Measuring Native Clang Baseline..."
	./scripts/run_perf.sh $(BIN_DIR)/pgo_O3_native
	@echo "Measuring Native Clang PGO..."
	./scripts/run_perf.sh $(BIN_DIR)/pgo_use_native
	@echo "Measuring Native Clang PGO + LTO + Inline..."
	./scripts/run_perf.sh $(BIN_DIR)/pgo_use_opt_native

# GCC PGO comparison (uses gcov-style profiles, not llvm-profdata)
pgo_gcc: dirs
	@echo "=== PGO Demo (GCC) ==="
	@rm -rf $(OUT_DIR)/gccprof
	mkdir -p $(OUT_DIR)/gccprof
	# 1) Baseline
	$(GCC) $(GCCFLAGS) src/pgo_demo/main.c -o $(BIN_DIR)/pgo_O3_gcc
	# 2) Instrumented build (write .gcda into out/gccprof)
	$(GCC) $(GCCFLAGS) -fprofile-generate=$(OUT_DIR)/gccprof src/pgo_demo/main.c -o $(BIN_DIR)/pgo_gen_gcc
	$(BIN_DIR)/pgo_gen_gcc > /dev/null
	$(BIN_DIR)/pgo_gen_gcc > /dev/null
	# 3) Use profile
	$(GCC) $(GCCFLAGS) -fprofile-use=$(OUT_DIR)/gccprof -fprofile-correction src/pgo_demo/main.c -o $(BIN_DIR)/pgo_use_gcc
	@echo "Measuring GCC Baseline..."
	./scripts/run_perf.sh $(BIN_DIR)/pgo_O3_gcc
	@echo "Measuring GCC PGO..."
	./scripts/run_perf.sh $(BIN_DIR)/pgo_use_gcc

# --- mllvm Demo ---
mllvm: dirs
	@echo "=== Running mllvm Demo ==="
	# Default
	$(CC) $(CFLAGS) src/mllvm_demo/sad.c -o $(BIN_DIR)/sad_default
	# Force Off
	$(CC) $(CFLAGS) -mllvm -sad-pattern-recognition=false src/mllvm_demo/sad.c -o $(BIN_DIR)/sad_sadOff
	# Force On
	$(CC) $(CFLAGS) -mllvm -sad-pattern-recognition=true src/mllvm_demo/sad.c -o $(BIN_DIR)/sad_sadOn
	
	@echo "Measuring Default..."
	./scripts/run_perf.sh $(BIN_DIR)/sad_default
	@echo "Measuring SAD Off..."
	./scripts/run_perf.sh $(BIN_DIR)/sad_sadOff
	@echo "Measuring SAD On..."
	./scripts/run_perf.sh $(BIN_DIR)/sad_sadOn

# Native Clang mllvm comparison
# Note: Native clang doesn't support -mllvm -sad-pattern-recognition option
mllvm_native: dirs
	@echo "=== mllvm Demo (Native Clang) ==="
	@echo "Note: Native clang doesn't support -mllvm -sad-pattern-recognition, only building default version"
	# Default only (native clang doesn't support SAD pattern recognition options)
	$(NATIVE_CLANG) $(CFLAGS) src/mllvm_demo/sad.c -o $(BIN_DIR)/sad_default_native
	
	@echo "Measuring Native Clang Default..."
	./scripts/run_perf.sh $(BIN_DIR)/sad_default_native

# GCC baseline for SAD demo (no -mllvm support)
mllvm_gcc: dirs
	@echo "=== SAD Demo (GCC baseline) ==="
	$(GCC) $(GCCFLAGS) src/mllvm_demo/sad.c -o $(BIN_DIR)/sad_O3_gcc
	@echo "Measuring GCC O3..."
	./scripts/run_perf.sh $(BIN_DIR)/sad_O3_gcc

# --- Loop Unroll Demo ---
unroll: dirs
	@echo "=== Running Loop Unroll Demo ==="
	# Baseline
	$(CC) $(CFLAGS) src/unroll_demo/unroll_test.c -o $(BIN_DIR)/unroll_bisheng
	
	@echo "Measuring Bisheng..."
	./scripts/run_perf.sh $(BIN_DIR)/unroll_bisheng

# Native Clang Loop Unroll comparison
unroll_native: dirs
	@echo "=== Loop Unroll Demo (Native Clang) ==="
	$(NATIVE_CLANG) $(CFLAGS) src/unroll_demo/unroll_test.c -o $(BIN_DIR)/unroll_native
	
	@echo "Measuring Native Clang..."
	./scripts/run_perf.sh $(BIN_DIR)/unroll_native

# GCC Loop Unroll comparison
unroll_gcc: dirs
	@echo "=== Loop Unroll Demo (GCC) ==="
	$(GCC) $(GCCFLAGS) src/unroll_demo/unroll_test.c -o $(BIN_DIR)/unroll_gcc
	@echo "Measuring GCC..."
	./scripts/run_perf.sh $(BIN_DIR)/unroll_gcc

# Native Clang comparison target
native_clang: dirs
	@echo "=== Running Native Clang Comparison ==="
	$(MAKE) lto_native
	$(MAKE) pgo_native
	$(MAKE) mllvm_native
	$(MAKE) unroll_native

# Generate LLVM IR for comparison
ir: dirs
	@echo "=== Generating LLVM IR ==="
	$(MAKE) ir_lto
	$(MAKE) ir_pgo
	$(MAKE) ir_mllvm
	$(MAKE) ir_unroll

# LTO IR generation
ir_lto: dirs
	@echo "=== Generating LTO IR ==="
	# Bisheng: Baseline
	$(CC) $(CFLAGS) -emit-llvm -S src/lto_demo/main.c -o $(IR_DIR)/lto_main_bisheng_O3.ll
	$(CC) $(CFLAGS) -emit-llvm -S src/lto_demo/lib.c -o $(IR_DIR)/lto_lib_bisheng_O3.ll
	# Bisheng: LTO
	$(CC) $(CFLAGS) -flto -emit-llvm -S src/lto_demo/main.c -o $(IR_DIR)/lto_main_bisheng_flto.ll
	$(CC) $(CFLAGS) -flto -emit-llvm -S src/lto_demo/lib.c -o $(IR_DIR)/lto_lib_bisheng_flto.ll
	# Native Clang: Baseline
	$(NATIVE_CLANG) $(CFLAGS) -emit-llvm -S src/lto_demo/main.c -o $(IR_DIR)/lto_main_native_O3.ll
	$(NATIVE_CLANG) $(CFLAGS) -emit-llvm -S src/lto_demo/lib.c -o $(IR_DIR)/lto_lib_native_O3.ll
	# Native Clang: LTO
	$(NATIVE_CLANG) $(CFLAGS) -flto -emit-llvm -S src/lto_demo/main.c -o $(IR_DIR)/lto_main_native_flto.ll
	$(NATIVE_CLANG) $(CFLAGS) -flto -emit-llvm -S src/lto_demo/lib.c -o $(IR_DIR)/lto_lib_native_flto.ll

# PGO IR generation
ir_pgo: dirs
	@echo "=== Generating PGO IR ==="
	# Bisheng: Baseline
	$(CC) $(CFLAGS) -emit-llvm -S src/pgo_demo/main.c -o $(IR_DIR)/pgo_bisheng_O3.ll
	# Bisheng: PGO Use (need to generate profile first)
	@rm -f $(PROF_RAW_DIR)/pgo_ir_*.profraw || true
	$(CC) $(CFLAGS) -fprofile-generate -emit-llvm -S src/pgo_demo/main.c -o $(IR_DIR)/pgo_bisheng_gen.ll
	$(CC) $(CFLAGS) -fprofile-generate src/pgo_demo/main.c -o $(BIN_DIR)/pgo_gen_ir
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_ir_%p.profraw" $(BIN_DIR)/pgo_gen_ir > /dev/null
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_ir_%p.profraw" $(BIN_DIR)/pgo_gen_ir > /dev/null
	llvm-profdata merge $(PROF_RAW_DIR)/pgo_ir_*.profraw -o $(PROF_DATA_DIR)/pgo_ir.profdata
	$(CC) $(CFLAGS) -fprofile-use=$(PROF_DATA_DIR)/pgo_ir.profdata -emit-llvm -S src/pgo_demo/main.c -o $(IR_DIR)/pgo_bisheng_use.ll
	# Native Clang: Baseline
	$(NATIVE_CLANG) $(CFLAGS) -emit-llvm -S src/pgo_demo/main.c -o $(IR_DIR)/pgo_native_O3.ll
	# Native Clang: PGO Use (need to generate profile first)
	@rm -f $(PROF_RAW_DIR)/pgo_ir_native_*.profraw || true
	$(NATIVE_CLANG) $(CFLAGS) -fprofile-generate -emit-llvm -S src/pgo_demo/main.c -o $(IR_DIR)/pgo_native_gen.ll
	$(NATIVE_CLANG) $(CFLAGS) -fprofile-generate src/pgo_demo/main.c -o $(BIN_DIR)/pgo_gen_ir_native
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_ir_native_%p.profraw" $(BIN_DIR)/pgo_gen_ir_native > /dev/null
	LLVM_PROFILE_FILE="$(PROF_RAW_DIR)/pgo_ir_native_%p.profraw" $(BIN_DIR)/pgo_gen_ir_native > /dev/null
	$(NATIVE_PROFDATA) merge $(PROF_RAW_DIR)/pgo_ir_native_*.profraw -o $(PROF_DATA_DIR)/pgo_ir_native.profdata
	$(NATIVE_CLANG) $(CFLAGS) -fprofile-use=$(PROF_DATA_DIR)/pgo_ir_native.profdata -emit-llvm -S src/pgo_demo/main.c -o $(IR_DIR)/pgo_native_use.ll

# mllvm IR generation
ir_mllvm: dirs
	@echo "=== Generating mllvm IR ==="
	# Bisheng: Default
	$(CC) $(CFLAGS) -emit-llvm -S src/mllvm_demo/sad.c -o $(IR_DIR)/sad_bisheng_default.ll
	# Bisheng: SAD Off
	$(CC) $(CFLAGS) -mllvm -sad-pattern-recognition=false -emit-llvm -S src/mllvm_demo/sad.c -o $(IR_DIR)/sad_bisheng_sadOff.ll
	# Bisheng: SAD On
	$(CC) $(CFLAGS) -mllvm -sad-pattern-recognition=true -emit-llvm -S src/mllvm_demo/sad.c -o $(IR_DIR)/sad_bisheng_sadOn.ll
	# Native Clang: Default only (native clang doesn't support SAD pattern recognition options)
	$(NATIVE_CLANG) $(CFLAGS) -emit-llvm -S src/mllvm_demo/sad.c -o $(IR_DIR)/sad_native_default.ll


# Loop Unroll IR generation
ir_unroll: dirs
	@echo "=== Generating Loop Unroll IR ==="
	# Bisheng
	$(CC) $(CFLAGS) -emit-llvm -S src/unroll_demo/unroll_test.c -o $(IR_DIR)/unroll_bisheng.ll
	# Native Clang
	$(NATIVE_CLANG) $(CFLAGS) -emit-llvm -S src/unroll_demo/unroll_test.c -o $(IR_DIR)/unroll_native.ll

clean:
	rm -rf $(OUT_DIR)
