FROM debian:trixie-slim

ARG BWDC_VERSION=2026.11.0

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      ca-certificates curl unzip gettext-base libatomic1 \
      libsecret-1-0 libstdc++6 jq && \
    rm -rf /var/lib/apt/lists/*

# Official bwdc CLI binary from Bitwarden GitHub releases
RUN curl -fsSL "https://github.com/bitwarden/directory-connector/releases/download/v${BWDC_VERSION}/bwdc-linux-${BWDC_VERSION}.zip" \
      -o /tmp/bwdc.zip && \
    unzip /tmp/bwdc.zip -d /tmp/bwdc && \
    mv /tmp/bwdc/bwdc /usr/local/bin/bwdc && \
    mv /tmp/bwdc/dc_native.linux-x64-gnu.node /usr/local/bin/dc_native.linux-x64-gnu.node && \
    chmod +x /usr/local/bin/bwdc && \
    rm -rf /tmp/bwdc /tmp/bwdc.zip

# Official Bitwarden CLI (bw) fuer Auto-Confirm von Org-Mitgliedern
RUN curl -fsSL "https://vault.bitwarden.com/download/?app=cli&platform=linux" \
      -o /tmp/bw.zip && \
    unzip /tmp/bw.zip -d /tmp/bw && \
    mv /tmp/bw/bw /usr/local/bin/bw && \
    chmod +x /usr/local/bin/bw && \
    rm -rf /tmp/bw /tmp/bw.zip

# Non-root user
RUN groupadd -g 1000 bwdc && \
    useradd -u 1000 -g bwdc -m -s /bin/bash bwdc && \
    mkdir -p "/home/bwdc/.config/Bitwarden Directory Connector" && \
    mkdir -p "/home/bwdc/.config/Bitwarden CLI" && \
    chown -R bwdc:bwdc /home/bwdc

COPY --chown=bwdc:bwdc entrypoint.sh /usr/local/bin/entrypoint.sh
COPY --chown=bwdc:bwdc data.json.tmpl /home/bwdc/data.json.tmpl
RUN chmod +x /usr/local/bin/entrypoint.sh

# Plaintext-Modus: Secrets werden in data.json gespeichert statt im Keyring.
# Offizieller Modus fuer headless/Container-Umgebungen ohne D-Bus/Keyring.
ENV BITWARDENCLI_CONNECTOR_PLAINTEXT_SECRETS=true

USER bwdc
WORKDIR /home/bwdc

ENTRYPOINT ["entrypoint.sh"]
