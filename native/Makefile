# Builds the native half of Zero Gravity with nothing but Apple's command line tools.
#
#   make            build the app binary
#   make test       build and run the unit tests
#   make integration  drive a real browser window in the background (needs permissions, see the test)
#   make clean      remove build output

ROOT      := $(abspath ..)
OUT       := $(ROOT)/build/native
MIN_MACOS := 14.0

CXX       := clang++
CXXFLAGS  := -std=c++20 -O3 -Wall -Wextra -Wno-unused-parameter -fobjc-arc \
             -mmacosx-version-min=$(MIN_MACOS) -Isrc -MMD -MP
FRAMEWORKS := Accelerate AVFoundation Carbon Cocoa CoreML CoreGraphics QuartzCore ScreenCaptureKit ServiceManagement CoreAudio
LDFLAGS   := -mmacosx-version-min=$(MIN_MACOS) $(addprefix -framework ,$(FRAMEWORKS))

APP_SRC   := $(wildcard src/*/*.cpp src/*/*.mm)
TEST_SRC  := $(wildcard tests/*.cpp) $(wildcard src/core/*.cpp)
APP_OBJ   := $(APP_SRC:%=$(OUT)/%.o)
TEST_OBJ  := $(TEST_SRC:%=$(OUT)/%.o)

.PHONY: all test integration clean
all: $(OUT)/ZeroGravity

$(OUT)/ZeroGravity: $(APP_OBJ)
	$(CXX) $^ $(LDFLAGS) -o $@

$(OUT)/tests/run: $(TEST_OBJ)
	$(CXX) $^ -mmacosx-version-min=$(MIN_MACOS) -o $@

test: $(OUT)/tests/run
	$(OUT)/tests/run

$(OUT)/tests/bystander: $(OUT)/tests/integration/bystander.mm.o
	$(CXX) $^ -mmacosx-version-min=$(MIN_MACOS) -framework Cocoa -o $@

integration: all $(OUT)/tests/bystander
	python3 tests/integration/control_test.py

$(OUT)/%.o: %
	@mkdir -p $(dir $@)
	$(CXX) $(CXXFLAGS) -c $< -o $@

clean:
	rm -rf $(OUT)

-include $(APP_OBJ:.o=.d) $(TEST_OBJ:.o=.d)
