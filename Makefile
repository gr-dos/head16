# Build head.com for 16-bit MS-DOS with JWasm.
#   make                    fetch and build the pinned JWasm into
#                           build/tools, then assemble head.com
#   make JWASM=/path/jwasm  use that JWasm instead
#   make test               run the test suite under DOSBox-X
#   make dist               build/head16-VERSION.zip
#
# head.com is one flat binary assembled from head.asm, with no linker
# and no library, so the same source and JWasm give the same bytes.

VERSION   := $(shell cat VERSION)
TOOLS_ENV := build/tools.env
JWFLAGS    = -q -bin -WX -X

head.com: head.asm VERSION $(TOOLS_ENV)
	. ./$(TOOLS_ENV) && "$$JWASM" $(JWFLAGS) -DVERSION=$(VERSION) -Fo$@ head.asm

# The pinned JWasm (scripts/fetch-jwasm), as a shell assignment.
$(TOOLS_ENV): scripts/fetch-jwasm
	mkdir -p build
	jwasm=$(if $(JWASM),$(JWASM),$$(scripts/fetch-jwasm $(CURDIR)/build/tools)) \
	  && printf 'JWASM=%s\n' "$$jwasm" > $@

# Test helpers (8086 .COM programs).
HELPERS = build/err2out.com build/keys.com build/scrdump.com

build/%.com: tests/%.asm $(TOOLS_ENV)
	. ./$(TOOLS_ENV) && "$$JWASM" $(JWFLAGS) -Fo$@ $<

test: head.com $(HELPERS)
	sh tests/run.sh $(CURDIR)/head.com $(CURDIR)/build

# The release archive: the program, its GR-DOS help topic, and the
# notices.
DIST = build/head16-$(VERSION).zip

dist: $(DIST)

$(DIST): head.com help/topics/HEAD.txt README.md LICENSE VERSION
	rm -rf build/dist $@
	mkdir -p build/dist/help/topics
	cp head.com README.md LICENSE VERSION build/dist/
	cp help/topics/HEAD.txt build/dist/help/topics/
	cd build/dist && zip -q -X -r ../head16-$(VERSION).zip .

# Keeps the fetched JWasm (build/tools).
clean:
	rm -rf head.com *.err *.lst \
	  $(filter-out build/tools build/tools.env,$(wildcard build/*))

.PHONY: test dist clean
