CC := clang
GCC := gcc

CFLAGS := -O3 -mcpu=native
GCCFLAGS := -O3 -mcpu=native
PGO_OPT_FLAGS := -flto=thin -mllvm -enable-aggressive-inline
OUT_DIR := out
BIN_DIR := $(OUT_DIR)/bin
PROF_RAW_DIR := $(OUT_DIR)/profraw
PROF_DATA_DIR := $(OUT_DIR)/profdata
LOG_DIR := $(OUT_DIR)/logs

.PHONY: all clean lto pgo mllvm gcc dirs

all: lto pgo mllvm

# Run GCC comparison experiments (baseline / LTO / PGO where applicable)
gcc: dirs
	@echo "=== Running GCC Comparison ==="
	$(MAKE) lto_gcc
	$(MAKE) pgo_gcc
	$(MAKE) mllvm_gcc

dirs:
	mkdir -p $(BIN_DIR) $(PROF_RAW_DIR) $(PROF_DATA_DIR) $(LOG_DIR)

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

# GCC baseline for SAD demo (no -mllvm support)
mllvm_gcc: dirs
	@echo "=== SAD Demo (GCC baseline) ==="
	$(GCC) $(GCCFLAGS) src/mllvm_demo/sad.c -o $(BIN_DIR)/sad_O3_gcc
	@echo "Measuring GCC O3..."
	./scripts/run_perf.sh $(BIN_DIR)/sad_O3_gcc

clean:
	rm -rf $(OUT_DIR)
