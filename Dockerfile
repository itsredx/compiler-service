# ── Nizam & Mantiq Cloud Run Compiler Container ───────────────────────
FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

# Install curl, archive tools, ca-certificates, and Node.js 20 LTS
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    xz-utils \
    ca-certificates \
    gnupg \
    && curl -fsSL https://deb.nodesource.com/setup_20.x | bash - \
    && apt-get install -y nodejs \
    && rm -rf /var/lib/apt/lists/*

# Install Zig 0.14.1 (the version the nizam release workflow uses for the
# wasm32-wasi link; nizam emits opaque-pointer IR that older LLVM rejects).
# Note: Zig renamed its release assets at 0.13 — the archive is now
# zig-<arch>-<os>-<ver>.tar.xz and unpacks to zig-<arch>-<os>-<ver>/.
ARG ZIG_VERSION=0.14.1
RUN curl -fsSL https://ziglang.org/download/${ZIG_VERSION}/zig-x86_64-linux-${ZIG_VERSION}.tar.xz \
    | tar -xJ -C /opt && ln -s /opt/zig-x86_64-linux-${ZIG_VERSION}/zig /usr/local/bin/zig

# Set persistent Zig cache directory
ENV ZIG_GLOBAL_CACHE_DIR=/opt/zig_cache
ENV ZIG_LOCAL_CACHE_DIR=/opt/zig_cache

WORKDIR /app

# Install native Nizam compiler binary and Tree-Sitter shared library.
# The 0.3.x binary bakes RPATH '$ORIGIN:$ORIGIN/../lib/mantiq', so from
# /usr/local/bin it resolves the parse lib at /usr/local/lib/mantiq.
COPY bin/nizam /usr/local/bin/nizam
COPY bin/libtree-sitter-mantiq.so /usr/local/lib/mantiq/libtree-sitter-mantiq.so
RUN chmod +x /usr/local/bin/nizam && /usr/local/bin/nizam version

# Install NPM dependencies
COPY package*.json ./
RUN npm install --omit=dev

# Copy compiler pipeline assets (the --lib-dir tree). runtime.c and the
# wasm32 tree-sitter archive were dropped in nizam 0.3.x — the compiler no
# longer probes for them, and the stale no-index wasm32 .a broke wasm-ld.
COPY mantiq/libtree-sitter-mantiq.a ./mantiq/
COPY mantiq/libtree-sitter-mantiq.so ./mantiq/
COPY mantiq/tree_sitter_helper.c ./mantiq/
COPY mantiq/tree_sitter_helper.o ./mantiq/
COPY mantiq/std/ ./mantiq/std/
COPY std/ ./std/
# Package std next to the binary too (version-gated stdlib fallback reads
# $ORIGIN/../lib/mantiq/std and compares std/VERSION against NIZAM_VERSION).
RUN cp -r ./mantiq/std /usr/local/lib/mantiq/std
COPY server.js ./

# Pre-compile Zig WASI libc + compiler-rt into the cache during the build so
# runtime compiles don't OOM on 512MB free-tier instances.
RUN mkdir -p /opt/zig_cache && \
    echo 'int main(){return 0;}' > /tmp/warm.c && \
    zig cc -target wasm32-wasi /tmp/warm.c -o /tmp/warm.wasm && \
    rm -f /tmp/warm.* && \
    chmod -R 777 /opt/zig_cache

# Set environment
ENV PORT=8080
ENV NODE_ENV=production
EXPOSE 8080

CMD ["node", "server.js"]
