FROM ghcr.io/home-assistant/base:3.24

LABEL \
    io.hass.type="app" \
    io.hass.name="Claude Terminal" \
    io.hass.description="Terminal interface for Claude Code CLI" \
    io.hass.url="https://github.com/zomtec/ha-claude-terminal" \
    org.opencontainers.image.title="Home Assistant Add-on: Claude Terminal" \
    org.opencontainers.image.description="Terminal interface for Anthropic's Claude Code CLI" \
    org.opencontainers.image.source="https://github.com/zomtec/ha-claude-terminal" \
    org.opencontainers.image.licenses="MIT"

# All runtime packages are baked into the image so startup never depends on
# the network (ttyd/tmux/jq were previously apk-installed on every boot).
# apk upgrade first: the base image's own packages are only as fresh as its
# last publish, and Alpine ships CVE fixes as package revisions in between.
# tempio comes with the base image; nothing here uses it, and its outdated Go
# libraries would fail the security scan.
RUN apk upgrade --no-cache \
    && apk add --no-cache \
    bash \
    curl \
    git \
    jq \
    nano \
    nginx \
    nodejs \
    npm \
    py3-aiohttp \
    py3-beautifulsoup4 \
    py3-pip \
    py3-requests \
    py3-yaml \
    python3 \
    tmux \
    tree \
    ttyd \
    vim \
    wget \
    yq \
    && rm /usr/bin/tempio

# uv from PyPI, pinned rather than from apk: uv versions move faster than
# Alpine's. musllinux wheels exist for both arches.
COPY requirements.txt /tmp/requirements.txt
RUN pip3 install --no-cache-dir --break-system-packages -r /tmp/requirements.txt \
    && rm /tmp/requirements.txt

# Keep the npm cache out of persistent storage so it never lands in HA backups
ENV npm_config_cache=/tmp/npm-cache

# Claude Code refuses --dangerously-skip-permissions as root unless the
# environment declares itself a disposable container — which HA add-ons are
ENV IS_SANDBOX=1

# The HA base image already runs ash with pipefail; restate it so hadolint
# (which only sees this file) knows the curl|tar pipe below is guarded
SHELL ["/bin/ash", "-o", "pipefail", "-c"]

# Bundled Claude Code CLI. This copy is frozen at image build time; when
# claude_auto_update is enabled, run.sh maintains a persistent native install
# in /data that takes precedence and keeps itself current.
# Fetched as the native musl binary straight from the npm registry rather
# than via `npm install -g`: the npm package is now only a wrapper that
# installs this same binary.
RUN case "$(apk --print-arch)" in \
        x86_64)  claude_pkg="linux-x64-musl" ;; \
        aarch64) claude_pkg="linux-arm64-musl" ;; \
        *) echo "Unsupported architecture: $(apk --print-arch)" >&2; exit 1 ;; \
    esac \
    && claude_version="$(curl -fsSL https://registry.npmjs.org/@anthropic-ai/claude-code/latest | jq -r .version)" \
    && curl -fsSL "https://registry.npmjs.org/@anthropic-ai/claude-code-${claude_pkg}/-/claude-code-${claude_pkg}-${claude_version}.tgz" \
        | tar -xz -C /tmp package/claude \
    && install -m 0755 /tmp/package/claude /usr/local/bin/claude \
    && rm -rf /tmp/package

WORKDIR /config

COPY run.sh /run.sh
COPY scripts/ /opt/scripts/
# Only names the version: uvx downloads it at runtime
COPY ha-mcp/requirements.txt /opt/ha-mcp/requirements.txt
RUN chmod +x /run.sh /opt/scripts/*.sh

# ttyd's own page plus ttyd-extras.js (the OSC 52 clipboard handler),
# served by run.sh via `ttyd --index`. Built here, once, from this image's
# ttyd, so the boot path never fetches or patches anything.
RUN /opt/scripts/build-ttyd-index.sh /opt/ttyd/index.html

# Use exec form for better signal handling
CMD ["/run.sh"]
