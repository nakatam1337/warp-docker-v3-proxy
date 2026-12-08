# Transparent proxy

The container can transparently proxy traffic that is routed to it, without any
client-side proxy configuration. This is useful when `warp-docker` is used as the
egress for another network (for example a WireGuard/AmneziaWG server or a router)
and you want *all* traffic - TCP and UDP - to leave through WARP.

Compared to the [NAT gateway](nat-gateway.md) mode this keeps the original
destination address of every packet, which means DNS and SNI-based routing still
work, and it does not require changing the default gateway of the client network.

> [!NOTE]
> Transparent proxy is Linux-only and requires `CAP_NET_ADMIN` (already added in
> the sample compose file) as well as the `TPROXY` netfilter module on the host.
>
> [!WARNING]
> GOST must be able to set `IP_TRANSPARENT` on its sockets. On some hosts this is
> refused inside containers even with `--privileged` (restricted `CAP_NET_ADMIN`
> or an LSM policy). Start the container with the config below and check the log
> for `failed to set IP_TRANSPARENT` before relying on it:
>
> ```bash
> docker logs warp 2>&1 | grep IP_TRANSPARENT
> ```
>
> If it fails, run the proxy in the host network namespace
> (`network_mode: host`) or use the [NAT gateway](nat-gateway.md) mode instead.

## How it works

GOST v3 (the default since this image switched from `ginuerzh/gost` to
[go-gost/gost](https://github.com/go-gost/gost)) provides two transparent
listeners:

| Protocol | Listener | Handler | Notes |
| -------- | -------- | ------- | ----- |
| TCP | `red` | `red` with `tproxy: true` | uses `TPROXY`, original source/destination preserved |
| UDP | `redu` | `redu` | UDP sessions are tunnelled, `ttl` controls session lifetime |

The container listens on `:1080` with both listeners. The host redirects packets
to those ports with `iptables`/`nftables` and policy routing.

`so_mark` (socket mark `0x40`) is set on every outgoing connection so the proxy's
own egress is never captured again by the redirect rules - this is what prevents
the classic routing loop.

## Enable it

1. Change `GOST_ARGS` in `docker-compose.yml`:

   ```yaml
   environment:
     - GOST_ARGS=-L red://:1080?tproxy=true&so_mark=64 -L redu://:1080?ttl=30s&so_mark=64
   ```

   Or keep the command line clean and use a configuration file (recommended for
   anything non-trivial), which is mounted and pointed to with `GOST_CONFIG`:

   ```yaml
   volumes:
     - ./gost.yml:/etc/gost/gost.yml:ro
   environment:
     - GOST_CONFIG=/etc/gost/gost.yml
   ```

   ```yaml
   # gost.yml
   services:
     - name: tcp-tproxy
       addr: ":1080"
       handler:
         type: red
         metadata:
           tproxy: true
       listener:
         type: red
         metadata:
           tproxy: true
       sockopts:
         mark: 64
     - name: udp-tproxy
       addr: ":1080"
       handler:
         type: redu
       listener:
         type: redu
         metadata:
           ttl: 30s
       sockopts:
         mark: 64
   ```

   The ports do **not** need to be published to the host when the redirect rules
   run in the same network namespace as the container (see below).

2. Make the client network use the container as its egress. The container must be
   reachable as a gateway. Either:

   - **host network namespace**: give the container `network_mode: host` (simplest,
     the rules below run on the host), or
   - **dedicated network**: attach the container to a network with a fixed address
     and run the rules on the host, using that address as `--on-ip`.

3. On the host (or in the container namespace), add the policy routing and the
   redirect rules. Example for a client subnet `10.9.9.0/24` and a container
   listening on `172.18.0.2:1080`:

   ```bash
   # TPROXY packets are delivered locally to the listening socket
   ip rule add fwmark 0x1 lookup 100
   ip route add local 0.0.0.0/0 dev lo table 100

   # TCP
   iptables -t mangle -N WARP_TPROXY
   iptables -t mangle -A WARP_TPROXY -d 127.0.0.0/8 -j RETURN
   iptables -t mangle -A WARP_TPROXY -d 10.9.9.0/24 -j RETURN
   iptables -t mangle -A WARP_TPROXY -p tcp -m mark --mark 0x40 -j RETURN
   iptables -t mangle -A WARP_TPROXY -p tcp -j TPROXY --on-ip 172.18.0.2 --on-port 1080 --tproxy-mark 0x1/0x1
   iptables -t mangle -A PREROUTING -s 10.9.9.0/24 -p tcp -j WARP_TPROXY

   # UDP
   iptables -t mangle -A WARP_TPROXY -p udp -j TPROXY --on-ip 172.18.0.2 --on-port 1080 --tproxy-mark 0x1/0x1
   iptables -t mangle -A PREROUTING -s 10.9.9.0/24 -p udp -j WARP_TPROXY
   ```

   > [!IMPORTANT]
   > Only redirect the traffic you want to send through WARP. Traffic that must use
   > the host's own addresses (for example IPv6 traffic, when the host only has a
   > handful of provider-assigned addresses) has to be excluded with a `RETURN`
   > rule. Otherwise clients will start using the host's addresses and/or you will
   > burn through provider quotas.

4. IPv6 is optional. WARP is dual-stack, so the proxy will happily dial IPv6
   destinations from Cloudflare's IPv6 addresses. If you want to proxy IPv6
   client traffic as well, repeat the rules above with `ip6tables` and
   `ip -6 rule`/`ip -6 route`. If you **don't** want clients to touch the host's
   IPv6 at all, simply don't add IPv6 rules - and keep the client's default route
   IPv4-only.

## Verify

```bash
# IPv4 egress
curl -s --socks5-hostname 127.0.0.1:1080 https://ipinfo.io/ip

# IPv6 egress (WARP is dual-stack)
curl -s --socks5-hostname 127.0.0.1:1080 https://api64.ipify.org

# WARP status
curl -s --socks5-hostname 127.0.0.1:1080 https://www.cloudflare.com/cdn-cgi/trace | grep -E '^(ip|warp)='
```

All three should report Cloudflare addresses and `warp=on`.

## Caveats

- `red`/`redu` listeners only exist in GOST v3. When building the image with
  `GOST_VERSION` < 3 (the legacy `ginuerzh/gost`), use `redirect://` (TCP only)
  instead.
- Transparent proxying of ICMP is not supported by GOST; ping from clients will
  not go through WARP.
- The proxy sees the original destination, so it performs DNS resolution itself
  when a destination is not an IP. Use `sniffing: true` if you need the original
  hostname for bypass rules.
