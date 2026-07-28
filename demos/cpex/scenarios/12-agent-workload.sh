#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Praxis Contributors
#
# Workload identity — the AGENT acts as itself, no human user in the loop.
# The agent presents only its SPIFFE JWT-SVID (X-Workload-Token) to
# get_directory, a route that authenticates SOLELY by the SVID
# (route-level `authentication: replace_inherited`). The gateway:
#
#   1. resolves caller_workload from the SVID (route-scoped identity — no
#      X-User-Token / Authorization needed or sent),
#   2. runs `delegate(..., subject: caller_workload)` — the OAuth delegator's
#      two legs: leg 1 presents the SVID as an RFC 7523 client_assertion
#      (type ...:jwt-spiffe) to authenticate as the hr-copilot-agent client;
#      leg 2 exchanges that token for a workday-api-scoped credential,
#   3. attaches the minted workday-api token to the upstream call.
#
# Contrast with 01-11 (user flows): those carry a human's X-User-Token +
# the client's Authorization; this one carries neither — the agent's own
# workload identity is the whole story.
#
# Needs the SPIRE layer up and the SPIFFE IdP + federated client configured:
#   docker compose -f docker-compose.yml -f docker-compose.spire.yml up -d
#   ./spire/setup-spiffe-idp.sh && ./spire/configure-federated-client.sh
# plus the gateway running (build-gateway.sh / restart.sh).

set -euo pipefail
source "$(dirname "$0")/_lib.sh"

SPIFFE_ID="${SPIFFE_ID:-spiffe://cpex.demo/agent/hr-copilot}"
# `aud` MUST be the realm issuer — Keycloak's SPIFFE federated client auth
# rejects an SVID whose sole audience isn't the authorization server.
REALM_ISSUER="${REALM_ISSUER:-http://localhost:8081/realms/cpex-demo}"

step "Agent (workload) → get_directory with its SPIFFE JWT-SVID (no user token)"
note "Expected: HTTP 200 — the route authenticates purely by the SVID"
note "Expected upstream: a workday-api-scoped token minted from the SVID (two-leg delegation)"

SVID=$( (cd "$DEMO_DIR" && docker compose -f docker-compose.yml -f docker-compose.spire.yml \
          exec -T spire-server /opt/spire/bin/spire-server jwt mint \
          -spiffeID "$SPIFFE_ID" -audience "$REALM_ISSUER") 2>/dev/null | tr -d '[:space:]')
if [ -z "$SVID" ]; then
  note "Could not mint an SVID — is the spire-server container up?"
  note "  docker compose -f docker-compose.yml -f docker-compose.spire.yml up -d spire-server spire-oidc"
  exit 1
fi

RAW=$(curl -isS --max-time 20 -X POST "$GATEWAY/mcp" \
  -H "Content-Type: application/json" \
  -H "X-Workload-Token: $SVID" \
  --data '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_directory","arguments":{}}}')
_print_response "$RAW"
show_last_audit get_directory
