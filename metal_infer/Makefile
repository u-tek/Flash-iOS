# The engine as a command line program, for the engine's tests (.github/workflows/qwen4-engine-test.yml).
# The app compiles infer.m through FlashMoEEngine.m instead.
#
#   make infer    build it
#   make clean    remove it
#
# The Metal shaders are compiled from source when it starts, so no offline Metal compiler is needed.

CC = clang
CFLAGS = -O2 -Wall -Wextra -fobjc-arc -DACCELERATE_NEW_LAPACK
FRAMEWORKS = -framework Metal -framework Foundation -framework Accelerate
LDFLAGS = -lpthread -lcompression

.PHONY: all clean

all: infer

infer: infer.m
	$(CC) $(CFLAGS) $(FRAMEWORKS) $(LDFLAGS) infer.m -o infer

clean:
	rm -f infer
