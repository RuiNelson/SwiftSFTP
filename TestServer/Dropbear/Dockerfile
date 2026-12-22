# Built with TestServer/ as the context, to share the users, keys and fixtures of the OpenSSH test server.
FROM debian:testing

# Dropbear has no SFTP server of its own: it runs OpenSSH's.
RUN apt-get update \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    dropbear-bin \
    openssh-sftp-server \
  && rm -rf /var/lib/apt/lists/* \
  && mkdir -p /etc/dropbear

COPY setup-test-server.sh /usr/local/bin/setup-test-server.sh
COPY Dropbear/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY KeyPairs /tmp/KeyPairs
COPY Fixtures /tmp/Fixtures

RUN chmod +x /usr/local/bin/setup-test-server.sh /usr/local/bin/docker-entrypoint.sh \
  && /usr/local/bin/setup-test-server.sh

EXPOSE 22 23

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
