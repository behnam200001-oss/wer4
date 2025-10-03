# Advanced Bitcoin Miner CUDA - Professional Makefile
CC := nvcc
CXX := g++
CFLAGS := -O3 -std=c++17 -arch=sm_80 -Xptxas -O3,-v -lineinfo
CFLAGS += --use_fast_math -Xcompiler -fopenmp -DNDEBUG
CFLAGS += -Xcompiler -fPIC --expt-relaxed-constexpr --expt-extended-lambda
CFLAGS += -Xcompiler -Wno-deprecated-declarations -Xcompiler -mno-amx-tile

# Include paths
CFLAGS += -I./src -I./src/core -I./src/crypto -I./src/bloom
CFLAGS += -I./src/gpu -I./src/address -I./src/storage
CFLAGS += -I./src/monitoring -I./src/utils -I./src/config
CFLAGS += -I./kernels -I./third_party/secp256k1/include
CFLAGS += -I./third_party/secp256k1/src
CFLAGS += -DGPU_BLOOM_OPTIMIZED -DMULTI_GPU_SUPPORT -DADVANCED_OPTIMIZATIONS

# CUDA error suppression
CFLAGS += -Xcudafe --diag_suppress=code_is_unreachable
CFLAGS += -Xcudafe --diag_suppress=initialization_not_reachable

# OpenSSL and system libraries
LDFLAGS := -L/usr/lib/x86_64-linux-gnu -L/usr/local/cuda/lib64
LIBS := -lcrypto -lssl -lpthread -ldl -lrt -fopenmp
CUDA_LIBS := -lcudart -lcuda -lcublas -lcurand

# secp256k1 library configuration
SECP256K1_INCLUDE = -I./third_party/secp256k1/include
SECP256K1_LIB = -L./third_party/secp256k1/.libs -lsecp256k1

# Add secp256k1 to compilation flags
CFLAGS += $(SECP256K1_INCLUDE)
LDFLAGS += $(SECP256K1_LIB)

# Source directories
SRC_DIRS := src src/core src/crypto src/bloom src/gpu src/address src/storage src/monitoring src/utils src/config
VPATH := $(SRC_DIRS) kernels

# Source files - با دقت بیشتر تعریف شده
SRCS_CU := \
    src/main.cu \
    src/address/address_factory.cu \
    src/bloom/bloom_kernels.cu \
    src/bloom/super_bloom_filter.cu \
    src/config/config_manager.cu \
    src/core/miner_engine.cu \
    src/crypto/hash_functions.cu \
    src/gpu/multi_gpu_manager.cu \
    src/monitoring/advanced_live_reporter.cu \
    src/monitoring/live_reporter.cu \
    src/storage/advanced_result_manager.cu \
    src/storage/result_manager.cu \
    src/utils/logger.cu

# New secp256k1 wrapper files (C++ instead of CUDA)
SRCS_CPP := \
    src/crypto/secp256k1_wrapper.cpp \
    src/crypto/advanced_secp256k1.cpp \
    src/utils/format_utils.cpp

# Object files
OBJS_CU := $(SRCS_CU:.cu=.o)
OBJS_CPP := $(SRCS_CPP:.cpp=.o)
OBJS := $(OBJS_CU) $(OBJS_CPP)

# Dependency files
DEPS := $(OBJS:.o=.d)

TARGET := bin/advanced_bitcoin_miner

.PHONY: all release debug profile clean distclean test help install-deps build-secp256k1

all: release

# Build secp256k1 library if needed
build-secp256k1:
	@echo "🔨 Building secp256k1 library..."
	@if [ ! -d "./third_party/secp256k1" ]; then \
		echo "📥 Cloning secp256k1 repository..."; \
		mkdir -p third_party; \
		cd third_party && git clone https://github.com/bitcoin-core/secp256k1.git; \
		cd secp256k1 && git checkout v0.3.2; \
	fi
	@cd third_party/secp256k1 && \
	if [ ! -f "./.libs/libsecp256k1.a" ]; then \
		echo "🔨 Configuring and compiling secp256k1..."; \
		./autogen.sh && \
		./configure --enable-module-recovery --enable-experimental --enable-module-ecdh && \
		make -j$(nproc); \
	fi
	@echo "✅ secp256k1 library ready"

release: CFLAGS += -DOPTIMIZED -DNDEBUG
release: build-secp256k1 dirs $(TARGET)

debug: CFLAGS += -G -g -DDEBUG -DGPU_DEBUG=1
debug: CFLAGS := $(filter-out -O3, $(CFLAGS)) -O0
debug: build-secp256k1 dirs $(TARGET)

profile: CFLAGS += -pg -DPROFILING -Xcompiler -pg
profile: LDFLAGS += -pg
profile: build-secp256k1 dirs $(TARGET)

$(TARGET): $(OBJS)
	@echo "🔗 Linking target..."
	$(CC) $(CFLAGS) -o $@ $(OBJS) $(LDFLAGS) $(LIBS) $(CUDA_LIBS)
	@echo "✅ Build completed: $(TARGET)"
	@echo "📊 Binary size:" $(shell du -h $(TARGET) | cut -f1)

%.o: %.cu
	@echo "🔨 Compiling CUDA $<..."
	$(CC) $(CFLAGS) -M -MT $@ -MF $(@:.o=.d) $<
	$(CC) $(CFLAGS) -c $< -o $@

%.o: %.cpp
	@echo "🔨 Compiling C++ $<..."
	$(CXX) $(CFLAGS) -c $< -o $@

dirs:
	@mkdir -p bin outputs/logs outputs/results data/addresses tests
	@mkdir -p build/src build/kernels build/crypto

clean:
	@echo "🧹 Cleaning build artifacts..."
	rm -f $(OBJS) $(DEPS) $(TARGET)
	rm -rf build/*

distclean: clean
	rm -rf outputs/* data/* logs/*
	@if [ -d "./third_party/secp256k1" ]; then \
		cd third_party/secp256k1 && make clean; \
	fi

test: debug
	@echo "🧪 Running tests..."
	@if [ -f "./scripts/run_tests.sh" ]; then \
		./scripts/run_tests.sh; \
	else \
		echo "⚠️  Test script not found"; \
	fi

install-deps:
	@echo "📦 Installing dependencies..."
	sudo apt-get update
	sudo apt-get install -y libssl-dev build-essential autoconf libtool
	@echo "✅ Dependencies installed"

help:
	@echo "Advanced Bitcoin Miner CUDA - Build System"
	@echo "Available targets:"
	@echo "  release     - Optimized release build"
	@echo "  debug       - Debug build with symbols"
	@echo "  profile     - Profiling build"
	@echo "  test        - Run test suite"
	@echo "  clean       - Clean build artifacts"
	@echo "  distclean   - Clean everything"
	@echo "  install-deps - Install system dependencies"
	@echo "  build-secp256k1 - Build secp256k1 library"