#!/bin/bash

# exit when any command fails
set -e

# create a tun device if not exist
# allow passing device to ensure compatibility with Podman
if [ ! -e /dev/net/tun ]; then
    sudo mkdir -p /dev/net
    sudo mknod /dev/net/tun c 10 200
    sudo chmod 600 /dev/net/tun
fi

# start dbus
sudo mkdir -p /run/dbus
if [ -f /run/dbus/pid ]; then
    sudo rm /run/dbus/pid
fi
sudo dbus-daemon --config-file=/usr/share/dbus-1/system.conf

# start the daemon
sudo warp-svc --accept-tos &

# sleep to wait for the daemon to start, default 2 seconds
sleep "$WARP_SLEEP"

# if /var/lib/cloudflare-warp/reg.json not exists, setup new warp client
if [ ! -f /var/lib/cloudflare-warp/reg.json ]; then
    # if /var/lib/cloudflare-warp/mdm.xml not exists or REGISTER_WHEN_MDM_EXISTS not empty, register the warp client
    if [ ! -f /var/lib/cloudflare-warp/mdm.xml ] || [ -n "$REGISTER_WHEN_MDM_EXISTS" ]; then
        warp-cli registration new && echo "Warp client registered!"
        # if a license key is provided, register the license
        if [ -n "$WARP_LICENSE_KEY" ]; then
            echo "License key found, registering license..."
            warp-cli registration license "$WARP_LICENSE_KEY" && echo "Warp license registered!"
        fi
    fi
else
    echo "Warp client already registered, skip registration"
fi

# disable qlog if DEBUG_ENABLE_QLOG is empty
if [ -z "$DEBUG_ENABLE_QLOG" ]; then
    warp-cli --accept-tos debug qlog disable
else
    warp-cli --accept-tos debug qlog enable
fi

# Configure WARP mode
if [ -n "$WARP_ENABLE_NAT" ]; then
    # NAT mode: full tunnel with routing
    echo "[NAT] Switching to warp mode..."
    warp-cli --accept-tos mode warp
    warp-cli --accept-tos connect

    # wait another seconds for the daemon to reconfigure
    sleep "$WARP_SLEEP"

    # enable NAT
    #
    # The rules must match the tunnel *interface* on the host (`CloudflareWARP`
    # inside this container's netns is the host side of the tunnel's veth pair,
    # %i), NOT the tunnel-owned address space. Every WARP registration shares
    # 172.16.0.2/32 + the WARP anycast routes, so when several warp containers
    # run on one host, `oifname "CloudflareWARP"` matches traffic of *all*
    # containers (rule compilation uses the current xfrm interface list, not a
    # per-container identity), and the host then masquerades it onto the wrong
    # tunnel. Matching on the host interface name keeps each container isolated,
    # and if the interface is renamed it degenerates to "no NAT" (fail closed)
    # instead of "leak via another WARP registration".
    #
    # The interface name is overridable with WARP_NAT_IFACE (accepts nft
    # wildcards, e.g. "veth*").
    WARP_NAT_IFACE="${WARP_NAT_IFACE:-CloudflareWARP}"
    echo "[NAT] Enabling NAT on interface '${WARP_NAT_IFACE}'..."

    render_nft_ruleset() {
        local family="$1" iface="$2"
        cat <<RULESET
table ${family} nat {
    chain WARP_NAT {
        type nat hook postrouting priority 100; policy accept;
        oifname "${iface}" masquerade
    }
}
table ${family} mangle {
    chain WARP_MANGLE {
        type filter hook forward priority mangle; policy accept;
        tcp flags syn tcp option maxseg size set rt mtu
    }
}
RULESET
    }

    # Apply IPv4 and IPv6 in a single transaction so a failure leaves no
    # half-applied state.
    { render_nft_ruleset ip  "$WARP_NAT_IFACE"; render_nft_ruleset ip6 "$WARP_NAT_IFACE"; } | sudo nft -f -
else
    # Proxy mode (default): local SOCKS5 proxy only, no routing table changes
    echo "[Proxy] Switching to proxy mode..."
    warp-cli --accept-tos mode proxy
    warp-cli --accept-tos proxy port 40000
    warp-cli --accept-tos connect
fi

# start the proxy
if [ -n "$GOST_CONFIG" ]; then
    exec gost -C "$GOST_CONFIG"
fi
exec gost $GOST_ARGS
