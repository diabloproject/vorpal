# Multi-stage Dockerfile for Vorpal
# Builds Vorpal binary and creates minimal runtime image

# Stage 1: Builder
FROM rust:1.89.0-slim as builder

# Install build dependencies
RUN apt-get update && apt-get install -y \
    build-essential \
    pkg-config \
    libssl-dev \
    protobuf-compiler \
    git \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build

# Copy workspace files
COPY Cargo.toml Cargo.lock rust-toolchain.toml ./
COPY cli ./cli
COPY config ./config
COPY sdk ./sdk

# Build release binary
RUN cargo build --release --bin vorpal

# Stage 2: Runtime
FROM ubuntu:24.04

# Install runtime dependencies
RUN apt-get update && apt-get install -y \
    ca-certificates \
    bubblewrap \
    git \
    curl \
    libssl3 \
    && rm -rf /var/lib/apt/lists/*

# Create vorpal user and group
RUN groupadd -r vorpal && useradd -r -g vorpal vorpal

# Create directories with proper permissions
RUN mkdir -p /var/lib/vorpal/key \
    /var/lib/vorpal/output \
    /var/lib/vorpal/registry \
    /tmp/vorpal-build && \
    chown -R vorpal:vorpal /var/lib/vorpal /tmp/vorpal-build

# Copy binary from builder
COPY --from=builder /build/target/release/vorpal /usr/local/bin/vorpal
RUN chmod +x /usr/local/bin/vorpal

# Switch to non-root user (comment out if you need root for docker-in-docker)
# USER vorpal

# Expose default port
EXPOSE 23151

# Health check
HEALTHCHECK --interval=30s --timeout=10s --start-period=40s --retries=3 \
    CMD ps aux | grep -v grep | grep vorpal || exit 1

# Set working directory
WORKDIR /var/lib/vorpal

# Default command
ENTRYPOINT ["/usr/local/bin/vorpal"]
CMD ["services", "start", "--services", "agent,registry,worker", "--port", "23151"]
