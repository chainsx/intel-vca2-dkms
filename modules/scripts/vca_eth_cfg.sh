#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# The trusted host publishes the script after starting CSM. VOP can arrive first.
set -eu
export VCA_IFACE=${1:-eth0}
[[ $VCA_IFACE != */* && $(basename "$(readlink "/sys/class/net/$VCA_IFACE/device/driver")") == vca_virtio_net ]] || exit 1
for ((i=0; i<60; ++i)); do
    if script=$(cat /sys/class/vca/vca/net_config 2>/dev/null) && [[ -n $script ]]; then
        # Old hosts generate literal eth0 commands.
        if [[ $script != *VCA_IFACE* && $VCA_IFACE != eth0 ]]; then
            echo "Legacy host requires eth0. Update vcactl before configuring $VCA_IFACE." >&2
            exit 1
        fi
        exec bash -e -c "$script"
    fi
    sleep 1
done
echo "Timed out waiting for VCA net_config" >&2
exit 1
