#!/bin/bash

# In proxy mode, WARP only routes traffic through the SOCKS5 proxy (port 40000)
# Container's direct traffic is NOT routed through WARP
# So we must test via the proxy
curl -fsS --socks5-hostname 127.0.0.1:40000 "https://cloudflare.com/cdn-cgi/trace" | grep -qE "warp=(plus|on)" || exit 1
exit 0
