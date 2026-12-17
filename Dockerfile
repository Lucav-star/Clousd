# syntax=docker/dockerfile:1
FROM ubuntu:24.04

LABEL maintainer="VORTEXA CLOUD VPS"
LABEL description="Ubuntu 24.04 LTS Cloud Container VPS for Railway with OpenSSH, Persistent Volume, and F-IaNpanel auto-installer"

ARG DEBIAN_FRONTEND=noninteractive
ARG NODE_MAJOR=20

# Default non-secret environment variables (override via Railway Variables)
ENV TZ=Asia/Jakarta \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    DATA_DIR=/data \
    LOGIN_USERNAME=vortexa \
    SSH_PORT=2222 \
    PORT=8080 \
    PANEL_INTERNAL_PORT=3000 \
    PANEL_REPO_URL=https://github.com/Lucav-star/F-IaNpanel.git \
    PANEL_BRANCH=main \
    ENABLE_NGINX=false \
    APP_HOME=/opt/vortexa

# 1. Install base Ubuntu 24.04 LTS packages (no sudo required as container build runs as root)
RUN apt-get update && apt-get install -y --no-install-recommends \
    bash \
    ca-certificates \
    curl \
    wget \
    git \
    gnupg \
    nano \
    vim \
    unzip \
    zip \
    tar \
    openssh-server \
    supervisor \
    screen \
    tmux \
    nginx \
    python3 \
    python3-pip \
    python3-venv \
    openssl \
    jq \
    tzdata \
    procps \
    net-tools \
    iputils-ping \
    htop \
    locales \
    build-essential \
    && ln -snf "/usr/share/zoneinfo/${TZ}" /etc/localtime \
    && echo "${TZ}" > /etc/timezone \
    && locale-gen en_US.UTF-8 \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# 2. Install Node.js 20 LTS & npm via official NodeSource repo, plus PM2 globally
RUN mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
       | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${NODE_MAJOR}.x nodistro main" \
       > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends nodejs \
    && npm install -g pm2 --no-audit --no-fund \
    && npm cache clean --force \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# 3. Disable default nginx site auto-start (managed on-demand via ENABLE_NGINX=true to save RAM on Railway Free)
RUN rm -f /etc/nginx/sites-enabled/default || true

# 4. Prepare OpenSSH runtime directory & default non-root sshd drop-in directory
RUN mkdir -p /run/sshd /etc/ssh/sshd_config.d /var/log/supervisor /var/run/supervisor "${APP_HOME}/scripts" "${APP_HOME}/supervisor" "${DATA_DIR}" \
    && chmod 0755 /run/sshd

# 5. Copy project files
COPY config.js "${APP_HOME}/config.js"
COPY startup.sh "${APP_HOME}/startup.sh"
COPY scripts/ "${APP_HOME}/scripts/"
COPY supervisor/services.conf /etc/supervisor/conf.d/vortexa.conf

RUN chmod +x "${APP_HOME}/startup.sh" "${APP_HOME}/scripts/"*.sh \
    && chmod 0644 "${APP_HOME}/config.js" /etc/supervisor/conf.d/vortexa.conf

WORKDIR "${APP_HOME}"

# Documented container ports (expose dynamic web PORT and SSH_PORT)
EXPOSE 8080 2222

# Container healthcheck (checks lightweight Node.js health/proxy server)
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD ["bash", "/opt/vortexa/scripts/healthcheck.sh"]

STOPSIGNAL SIGTERM

ENTRYPOINT ["/opt/vortexa/startup.sh"]
