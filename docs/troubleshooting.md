# Build troubleshooting

## `Temporary failure resolving 'deb.debian.org'` / `Unable to locate package curl`

Docker copies the host's `/etc/resolv.conf` into the build and runtime
containers. On many VPS the host only has **IPv6 nameservers** (for example
`2001:...`) while Docker networking is IPv4-only and has no IPv6 default route.
The containers then cannot reach any resolver and every download fails.

You can verify it with a throwaway container:

```bash
# empty output = DNS is broken inside containers
docker run --rm alpine:3.20 getent ahostsv4 deb.debian.org
```

Fix it on the Docker daemon instead of the (often immutable) host
`/etc/resolv.conf`, so both builds and running containers get working IPv4
resolvers:

```json
// /etc/docker/daemon.json
{
  "dns": ["1.1.1.1", "1.0.0.1"]
}
```

```bash
systemctl restart docker
```

> [!NOTE]
> Restarting the daemon restarts all running containers (unless they use
> `--restart=no`). Point the entries at resolvers you trust; they apply to every
> container on the host, not just this image.

After that the check above should print an IPv4 address and the build should
succeed.
