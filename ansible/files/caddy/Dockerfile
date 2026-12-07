# ~/git/lab/ansible/files/caddy/Dockerfile
# Caddy with the Porkbun DNS plugin. Versions come from build args (set in playbooks/nuc.yml).
# Arg names avoid CADDY_VERSION, which the official builder image already defines as an ENV.
# Note to self: VERSION was returning "vv1.2.3". RELEASE doesn't add the extra "v" in the playbook
ARG CADDY_RELEASE
ARG PORKBUN_RELEASE

FROM caddy:${CADDY_RELEASE}-builder AS builder
ARG CADDY_RELEASE
ARG PORKBUN_RELEASE
RUN xcaddy build v${CADDY_RELEASE} --with github.com/caddy-dns/porkbun@v${PORKBUN_RELEASE}

FROM caddy:${CADDY_RELEASE}
COPY --from=builder /usr/bin/caddy /usr/bin/caddy
