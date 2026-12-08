# warp-docker

[![Docker Pulls](https://img.shields.io/docker/pulls/caomingjun/warp)](https://hub.docker.com/r/caomingjun/warp)
![WARP version in latest image](https://img.shields.io/endpoint?url=https%3A%2F%2Fgist.githubusercontent.com%2Fcmj2002%2F3be8f0c02363f9e98dd3048b5174765a%2Fraw%2Fwarp-version-badge.json)
![GOST version in latest image](https://img.shields.io/endpoint?url=https%3A%2F%2Fgist.githubusercontent.com%2Fcmj2002%2F3be8f0c02363f9e98dd3048b5174765a%2Fraw%2Fgost-version-badge.json)

Run official [Cloudflare WARP](https://1.1.1.1/) client in Docker.

> [!NOTE]
> Cannot guarantee that the [GOST](https://github.com/go-gost/gost) and WARP client contained in the image are the latest versions. If necessary, please [build your own image](#build).

> [!TIP]
> Since this fork the image ships **GOST v3** ([go-gost/gost](https://github.com/go-gost/gost)), the actively developed successor of `ginuerzh/gost` (v2, maintenance mode). It brings transparent `TPROXY` (TCP/UDP), `tungo` (tun2socks), traffic sniffing and YAML configuration - see [transparent proxy](docs/transparent-proxy.md). Images can still be built with any v2 version by passing `GOST_VERSION` and `GOST_REPO=ginuerzh/gost`.

> [!IMPORTANT]
> **Prebuilt images with GOST v3 are published on Docker Hub:** [`nakatamodem/warp-docker-v3`](https://hub.docker.com/r/nakatamodem/warp-docker-v3).
>
> ```yaml
> image: nakatamodem/warp-docker-v3:latest
> ```
>
> The default setup in this repository builds the image locally instead of pulling a prebuilt one (see [Start the container](#start-the-container)). The `caomingjun/warp` image is still built from the upstream repository with GOST v2.

## Usage

### Option 1: Use prebuilt image (recommended)

Pull the prebuilt image from Docker Hub and run it:

```yaml
# compose.yaml
services:
  warp:
    image: nakatamodem/warp-docker-v3:latest
    container_name: warp
    restart: always
    device_cgroup_rules:
      - 'c 10:200 rwm'
    ports:
      - "127.0.0.1:1080:1080"
    environment:
      - WARP_SLEEP=2
      # - WARP_LICENSE_KEY= # optional
      # - WARP_ENABLE_NAT=1 # enable nat
    cap_add:
      - MKNOD
      - AUDIT_WRITE
      - NET_ADMIN
    sysctls:
      - net.ipv6.conf.all.disable_ipv6=0
      - net.ipv4.conf.all.src_valid_mark=1
      # uncomment for nat
      # - net.ipv4.ip_forward=1
      # - net.ipv6.conf.all.forwarding=1
      # - net.ipv6.conf.all.accept_ra=2
    volumes:
      - ./data:/var/lib/cloudflare-warp
```

Run with:
```bash
docker compose up -d
```

### Option 2: Build locally

Build the image from this repository, then run it with Compose:

```bash
docker compose build
docker compose up -d
```

The local build uses `compose.yaml` with `GOST_VERSION=3.3.3` hardcoded.

Try it out to see if it works:

```bash
curl --socks5-hostname 127.0.0.1:1080 https://cloudflare.com/cdn-cgi/trace
```

If the output contains `warp=on` or `warp=plus`, the container is working properly. If the output contains `warp=off`, it means that the container failed to connect to the WARP service.

### Configuration

You can configure the container through the following environment variables:

- `WARP_SLEEP`: The time to wait for the WARP daemon to start, in seconds. The default is 2 seconds. If the time is too short, it may cause the WARP daemon to not start before using the proxy, resulting in the proxy not working properly. If the time is too long, it may cause the container to take too long to start. If your server has poor performance, you can increase this value appropriately.
- `WARP_LICENSE_KEY`: The license key of the WARP client, which is optional. If you have subscribed to WARP+ service, you can fill in the key in this environment variable. If you have not subscribed to WARP+ service, you can ignore this environment variable.
- `GOST_ARGS`: The arguments passed to GOST. The default is `-L :1080`, which means to listen on port 1080 in the container at the same time through HTTP and SOCKS5 protocols. If you want to have UDP support or use advanced features provided by other protocols, you can modify this parameter. For more information, refer to [GOST documentation](https://gost.run/en/). If you modify the port number, you may also need to modify the port mapping in the `docker-compose.yml`.

- `GOST_CONFIG`: Path to a GOST v3 configuration file (YAML/JSON) inside the container, for example `/etc/gost/gost.yml`. When set, it takes precedence over `GOST_ARGS` and GOST is started with `gost -C "$GOST_CONFIG"`. This is the recommended way to configure anything beyond the default proxy, e.g. transparent proxy listeners. See [transparent proxy](docs/transparent-proxy.md).
- `REGISTER_WHEN_MDM_EXISTS`: If set, will register consumer account (WARP or WARP+, in contrast to Zero Trust) even when `mdm.xml` exists. You usually don't need this, as `mdm.xml` are usually used for Zero Trust. However, some users may want to adjust advanced settings in `mdm.xml` while still using consumer account.
- `BETA_FIX_HOST_CONNECTIVITY`: If set, will add checks for host connectivity into healthchecks and automatically fix it if necessary. See [host connectivity issue](docs/host-connectivity.md) for more information.
- `WARP_ENABLE_NAT`: If set, will work as warp mode and turn NAT on. You can route L3 traffic through `warp-docker` to Warp. See [nat gateway](docs/nat-gateway.md) for more information.
- `WARP_NAT_IFACE`: (NAT mode only) Name of the host interface whose traffic is masqueraded onto this container's WARP tunnel. Defaults to `CloudflareWARP`, which is the per-container name Docker assigns to the host side of the tunnel (`veth`-pair / `%i`). nft wildcards are allowed (e.g. `veth*`). Keep the default unless your runtime renames the interface: matching the *address space* instead makes containers on one host masquerade onto each other's WARP tunnel (see the note below).

Data persistence: Use the host volume `./data` to persist the data of the WARP client. You can change the location of this directory or use other types of volumes. If you modify the `WARP_LICENSE_KEY`, please delete the `./data` directory so that the client can detect and register again.

> [!IMPORTANT]
> **Every WARP registration uses the same client address `172.16.0.2/32` and the same WARP anycast routes.** nft rules that match on tunnel-owned addresses (e.g. `172.16.0.0/12`) do not identify a container, they match traffic from **all** warp containers on the host. With two or more NAT-mode containers on one host, a shared `oifname "CloudflareWARP"` rule makes the host masquerade one container's traffic onto another container's tunnel (traffic then enters WARP twice and can leak onto the other registration). Since this fork the NAT rules match the host-side interface name instead (see `WARP_NAT_IFACE`), which keeps containers isolated.

For advanced usage or configurations, see [documentation](docs/README.md).

### Use other versions

The tag of docker image is in the format of `{WARP_VERSION}-{GOST_VERSION}`, for example, `2023.10.120-3.3.3` means that the WARP client version is `2023.10.120` and the GOST version is `3.3.3`. If you want to use other versions, you can specify the tag in the `docker-compose.yml`.

You can also use the `latest` tag to use the latest version of the image.

> [!NOTE]
> You can access the image built by a certain commit by using the tag `{WARP_VERSION}-{GOST_VERSION}-{COMMIT_SHA}`. Not all commits have images built.

> [!NOTE]
> Not all version combinations are available. Do check [the list of tags in Docker Hub](https://hub.docker.com/r/nakatamodem/warp-docker-v3/tags) before you use one. If the version you want is not available, you can [build your own image](#build).

#### EXPERIMENTAL: Debian slim variant

This repository now publishes an additional set of images based on Debian image `debian:bookworm-slim`. These images have the `slim-` prefix in their tags:

- `slim-latest`
- `slim-{WARP_VERSION}-{GOST_VERSION}`
- `slim-{WARP_VERSION}-{GOST_VERSION}-{COMMIT_SHA}`

The slim variants use a smaller base image (`debian:bookworm-slim`) to reduce image size and memory usage. However, tests are still ongoing to ensure that all functionalities work as expected. Use these images at your own risk. If you encounter any issues, please report them in the [issue #67](https://github.com/cmj2002/warp-docker/issues/67).

## Build

You can build the image locally. The default base image is **Ubuntu latest** (`ubuntu:latest`); you can override it with the `BASE_IMAGE` build arg:

```bash
docker build --build-arg GOST_VERSION=3.3.3 -t nakatamodem/warp-docker-v3:local .
# or with a specific base image:
# docker build --build-arg BASE_IMAGE=ubuntu:24.04 --build-arg GOST_VERSION=3.3.3 -t nakatamodem/warp-docker-v3:local .
```

`GOST_VERSION` defaults to the latest GOST release when omitted by the CI workflow; pass `GOST_REPO=ginuerzh/gost` to build with the legacy GOST v2.

The build is optimized:
- No `apt-get upgrade` (faster builds)
- `--no-install-recommends` (smaller image)
- `ca-certificates` included for HTTPS downloads

> [!TIP]
> If the build fails with `Temporary failure resolving 'deb.debian.org'` or `Unable to locate package curl`, your containers cannot reach the DNS servers from the host's `/etc/resolv.conf` (common on VPS with IPv6-only resolvers and no IPv6 routing in Docker). Point Docker at IPv4 resolvers in `/etc/docker/daemon.json` and restart the daemon:
>
> ```json
> { "dns": ["1.1.1.1", "1.0.0.1"] }
> ```

Or use Github Actions to build the image for you:

1. Fork this repository.
2. Create necessary variables and secrets in the repository settings:
   1. variable `REGISTRY`: for example, `docker.io` (Docker Hub)
   2. variable `IMAGE_NAME`: for example, `nakatamodem/warp-docker-v3`
   3. variable `DOCKER_USERNAME`: for example, `nakatamodem`
   4. secret `DOCKER_PASSWORD`: generate a token in Docker Hub and fill in the token
3. Manually trigger the workflow `Build and push image` in the Actions tab.

This will build the image with the latest version of WARP client and GOST and push it to the specified registry. You can also specify the version of GOST by giving input to the workflow. Building image with custom WARP client version is not supported yet.

If you want to build the image locally, you can use [`.github/workflows/build-publish.yml`](.github/workflows/build-publish.yml) as a reference.

## Common problems

### Proxying UDP or even ICMP traffic

The default `GOST_ARGS` is `-L :1080`, which provides HTTP and SOCKS5 proxy. If you want to proxy UDP or even ICMP traffic, you need to change the `GOST_ARGS`. Read the [GOST documentation](https://gost.run/en/) for more information. If you modify the port number, you may also need to modify the port mapping in the `docker-compose.yml`. For TCP+UDP transparent proxying (no client configuration at all) see [transparent proxy](docs/transparent-proxy.md); for L3 NAT gateway mode see [nat gateway](docs/nat-gateway.md).

### How to connect from another container

You may want to use the proxy from another container and find that you cannot connect to `127.0.0.1:1080` in that container. This is because the `docker-compose.yml` only maps the port to the host, not to other containers. To solve this problem, you can use the service name as the hostname, for example, `warp:1080`. You also need to put the two containers in the same docker network.

### "Operation not permitted" when open tun

Error like `{ err: Os { code: 1, kind: PermissionDenied, message: "Operation not permitted" }, context: "open tun" }` is caused by [a updated of containerd](https://github.com/containerd/containerd/releases/tag/v1.7.24). You need to pass the tun device to the container following the [instruction](docs/tun-not-permitted.md).

### NFT error on Synology or QNAP NAS

If you are using Synology or QNAP NAS, you may encounter an error like `Failed to run NFT command`. This is because both Synology and QNAP use old iptables, while WARP uses nftables. It can't be easily fixed since nftables need to be added when the kernel is compiled.

Possible solutions:
- If you don't need UDP support, use the WARP's proxy mode by following the instructions in the [documentation](docs/proxy-mode.md).
- If you need UDP support, run a fully virtualized Linux system (KVM) on your NAS or use another device to run the container.

References that might help:
- [Related issue](https://github.com/cmj2002/warp-docker/issues/16)
- [Request of supporting iptables in Cloudflare Community](https://community.cloudflare.com/t/legacy-support-for-docker-containers-running-on-synology-qnap/733983)

### Container runs well but cannot connect from host

This issue often arises when using Zero Trust. You may find that you can run `curl --socks5-hostname 127.0.0.1:1080 https://cloudflare.com/cdn-cgi/trace` inside the container, but cannot run this command outside the container (from host or another container). This is because Cloudflare WARP client is grabbing the traffic. See [host connectivity issue](docs/host-connectivity.md) for solutions.

### How to enable MASQUE / use with Zero Trust / set up WARP Connector / change health check parameters

See [documentation](docs/README.md).

### Permission issue when using Podman

See [documentation](docs/podman.md) for explaination and solution.

## Further reading

For how it works, read my [blog post](https://blog.caomingjun.com/run-cloudflare-warp-in-docker/en/#How-it-works).
