ARG BASE_IMAGE=ubuntu:latest

FROM ${BASE_IMAGE}

ARG WARP_VERSION
ARG GOST_VERSION
ARG GOST_REPO=go-gost/gost
ARG COMMIT_SHA
ARG TARGETPLATFORM

LABEL org.opencontainers.image.authors="cmj2002"
LABEL org.opencontainers.image.url="https://github.com/cmj2002/warp-docker"
LABEL WARP_VERSION=${WARP_VERSION}
LABEL GOST_VERSION=${GOST_VERSION}
LABEL GOST_REPO=${GOST_REPO}
LABEL COMMIT_SHA=${COMMIT_SHA}

COPY entrypoint.sh /entrypoint.sh
COPY ./healthcheck /healthcheck

# install dependencies and gost
RUN set -eux; \
    ARCH=$(uname -m); \
    case ${ARCH} in \
      "x86_64"|"amd64")  ARCH="amd64" ;; \
      "aarch64"|"arm64") ARCH="arm64" ;; \
      *) echo "Unsupported architecture: ${ARCH}"; exit 1 ;; \
    esac; \
    echo "Building for ${ARCH} with GOST ${GOST_VERSION} from ${GOST_REPO}"; \
    # Prefer IPv4 for downloads: the Docker builder has no IPv6 route and the
    # official images' mirrors are IPv6-only in their DNS answers.
    printf 'Acquire::ForceIPv4 "true";\n' > /etc/apt/apt.conf.d/99force-ipv4; \
    apt-get update; \
    # Install deps without recommends, skip upgrade to speed up build
    apt-get install -y --no-install-recommends curl gnupg lsb-release sudo jq ipcalc ca-certificates; \
    curl -4fsSL https://pkg.cloudflareclient.com/pubkey.gpg | gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg; \
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ $(lsb_release -cs) main" | tee /etc/apt/sources.list.d/cloudflare-client.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends cloudflare-warp; \
    rm -f /etc/apt/apt.conf.d/99force-ipv4; \
    apt-get clean; \
    apt-get autoremove -y; \
    rm -rf /var/lib/apt/lists/*; \
    MAJOR_VERSION=$(echo ${GOST_VERSION} | cut -d. -f1); \
    MINOR_VERSION=$(echo ${GOST_VERSION} | cut -d. -f2); \
    # GOST v3 (go-gost/gost) ships gost_<ver>_linux_<arch>.tar.gz with a statically linked `gost` inside.
    # GOST v2 (ginuerzh/gost) >= 2.12 uses the same archive naming, < 2.12 used gost-linux-<arch>-<ver>.gz.
    if [ "${MAJOR_VERSION}" -ge 3 ]; then \
      FILE_NAME="gost_${GOST_VERSION}_linux_${ARCH}.tar.gz"; \
    elif [ "${MINOR_VERSION}" -ge 12 ]; then \
      FILE_NAME="gost_${GOST_VERSION}_linux_${ARCH}.tar.gz"; \
    else \
      FILE_NAME="gost-linux-${ARCH}-${GOST_VERSION}.gz"; \
    fi; \
    echo "File name: ${FILE_NAME}"; \
    curl -4fsSL -o /tmp/${FILE_NAME} https://github.com/${GOST_REPO}/releases/download/v${GOST_VERSION}/${FILE_NAME}; \
    case "${FILE_NAME}" in \
      *.tar.gz) tar -xzf /tmp/${FILE_NAME} -C /tmp gost ;; \
      *.gz) gunzip /tmp/${FILE_NAME}; mv /tmp/${FILE_NAME%.gz} /tmp/gost ;; \
    esac; \
    install -m 0755 /tmp/gost /usr/bin/gost; \
    rm -f /tmp/${FILE_NAME}; \
    gost -V; \
    chmod +x /entrypoint.sh /healthcheck/index.sh; \
    useradd -m -s /bin/bash warp; \
    echo "warp ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/warp

USER warp

# Accept Cloudflare WARP TOS
RUN mkdir -p /home/warp/.local/share/warp && \
    echo -n 'yes' > /home/warp/.local/share/warp/accepted-tos.txt

ENV GOST_ARGS="-L :1080"
ENV GOST_CONFIG=
ENV WARP_SLEEP=2
ENV REGISTER_WHEN_MDM_EXISTS=
ENV WARP_LICENSE_KEY=
ENV BETA_FIX_HOST_CONNECTIVITY=
ENV WARP_ENABLE_NAT=
ENV WARP_NAT_IFACE=

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=3 \
  CMD /healthcheck/index.sh

ENTRYPOINT ["/entrypoint.sh"]
