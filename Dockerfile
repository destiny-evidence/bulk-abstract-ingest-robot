FROM ghcr.io/astral-sh/uv:python3.14-alpine

WORKDIR /app

# Enable bytecode compilation, copy from the cache instead of linking (it is a
# mounted volume), keep the uv cache where a non-root user can write to it, and
# put the virtualenv's executables on PATH.
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_CACHE_DIR=/tmp/uv_cache \
    PATH="/app/.venv/bin:$PATH"

# psycopg[binary] bundles libpq and every runtime dependency in uv.lock ships a
# musllinux wheel, so no compiler toolchain is needed.

# Build and run as the user compose.yaml uses (1000:1000). Files are owned by it
# from the start, so no `chown -R` layer has to duplicate the virtualenv, and
# Azure Container Apps (which has no `user:` setting) does not run the robot as root.
RUN mkdir -p /tmp/uv_cache /app/.data \
    && chmod 777 /tmp/uv_cache \
    && chown 1000:1000 /app /app/.data
USER 1000:1000

# Install dependencies into /app/.venv. With `package = false` in pyproject.toml
# the project itself is never installed, so this is the only sync needed.
RUN --mount=type=cache,target=/tmp/uv_cache,uid=1000,gid=1000 \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    uv sync --locked --no-install-project --no-dev

# Copy project files (pyproject.toml is read at runtime for the robot name and version)
COPY --chown=1000:1000 pyproject.toml uv.lock run_robot.py ./
COPY --chown=1000:1000 app/ app/
COPY --chown=1000:1000 .config/ .config/

# Reset the entrypoint, don't invoke `uv`
ENTRYPOINT []
