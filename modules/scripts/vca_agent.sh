#!/bin/bash
#
# Intel VCA Software Stack (VCASS)
#
# Copyright(c) 2016-2017 Intel Corporation.
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License, version 2, as
# published by the Free Software Foundation.
#
# This program is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
# General Public License for more details.
#
# The full GNU General Public License is included in this distribution in
# the file called "COPYING".
#
# Intel VCA Scripts.
#

export PATH=$PATH:/sbin
export PATH=$PATH:/bin

FINISH=false

cleanup()
{
	FINISH=true
}

trap cleanup SIGHUP

set_have_ip()
{
	echo "net_device_ready" > /sys/class/vca/vca/state
}

set_have_no_ip()
{
	echo "net_device_no_ip" > /sys/class/vca/vca/state
}

set_have_no_device()
{
	echo "net_device_down" > /sys/class/vca/vca/state
}

set_have_device()
{
	echo "net_device_up" > /sys/class/vca/vca/state
}

find_default_interface()
{
	local dev ETH
	export INTERFACE=""
	for dev in /sys/class/net/*; do
		[[ $(readlink "$dev/device/driver") == */vca_virtio_net ]] || continue
		ETH=${dev##*/}
		break
	done
	[[ -n $ETH ]] || return 0
	if [ -h "/sys/class/net/$ETH/brport/bridge" ]; then
		export INTERFACE=`readlink /sys/class/net/$ETH/brport/bridge | rev | cut -d '/' -f 1 |rev`
	else
		export INTERFACE=$ETH
	fi
}

start_dhclient()
{
	find_default_interface
	[[ -n $INTERFACE ]] || return 1
	dhclient "$@" "$INTERFACE"
	return $?
}


state_manager()
{
	IFACE=$1
	if [ -z "$IFACE" ]; then
		set_have_no_device
		return
	fi
	if [ ! -e "/sys/class/vca/vca/state" ]; then
		return
	fi
	STATE=$( cat /sys/class/vca/vca/state)
	if [ -z "$STATE" ]; then
		return
	fi

	HAVE_IFACE=`ip link show | grep $IFACE`
	IP=$( ip addr show dev $IFACE |grep "inet " )
	case $STATE in
		net_device_down)
			if [ "$HAVE_IFACE" != "" ]; then
				set_have_device
			fi
			;;
		net_device_ready)
			if [ -z "$IP" ]; then
				set_have_no_ip
			fi
			;;
		net_device_no_ip | dhcp_error)
			if [ -n "$IP" ]; then
				set_have_ip
			fi
			;;
		*)
			if [ "$HAVE_IFACE" == "" ]; then
				set_have_no_device
				return
			fi

			if [ -z "$IP" ]; then
				set_have_no_ip
			else
				set_have_ip
			fi
			;;
	esac
}

run_sys_config()
{
	while [ ! -e "/sys/class/vca/vca/sys_config" ]; do
		sleep 1
	done

	bash "/sys/class/vca/vca/sys_config"
}


# sysfs treats every write as a complete reply. Bash printf can issue one
# write per line when stdout is /sys. Buffer up to PAGE_SIZE - 1 on a pipe.
csa_reply()
{
	dd bs=4095 count=1 iflag=fullblock status=none > /sys/class/vca/vca/csa_mem
}

listener()
{
	INPUT=''
	while ! $FINISH; do
		INPUT=$( cat /sys/class/vca/vca/csa_mem )
		find_default_interface
		case $INPUT in
			console)
				snapshot=$(/usr/sbin/vca-console) || snapshot="tty1 unavailable"
				printf '%s\n' "$snapshot" | csa_reply
				;;
			os_info)
				OS_INFO="$(head -n6 /etc/os-release)"
                                KERNEL="$(uname -r)"
				VCA_MODULES_VERSION="$(get_modules_version)"
                                echo -e "$OS_INFO\nKERNEL=\"$KERNEL\"\nVCA_MODULES_VERSION=\"$VCA_MODULES_VERSION\"" | csa_reply
				;;
			sensors)
				sensors coretemp-isa-0000 2>&1 | csa_reply
				;;
			ip)
				reply=$(ip addr show dev "$INTERFACE") || reply="VCA link unavailable"
				printf '%s\n' "$reply" | csa_reply
				;;
			ip_stats)
				ip -s -s link show dev "$INTERFACE" 2>&1 | csa_reply
				;;
			dhcp_renew)
				if [[ $(mount | grep " / type nfs") ]]; then
					echo "Cannot renew DHCP for systems with rootfs mounted via nfs (i.e. persistent OS), as this may lead to OS crash" | csa_reply
					continue
				fi
				echo "dhcp_in_progress" > /sys/class/vca/vca/state
				[[ -n $INTERFACE ]] && dhclient -r "$INTERFACE" && start_dhclient -timeout 15 -1
				if [ $? -ne 0 ]; then
					echo "dhcp_error" > /sys/class/vca/vca/state
					echo "Couldn't renew DHCP lease" | csa_reply
				else
					echo "dhcp_done" > /sys/class/vca/vca/state
					echo "DHCP lease renewed" | csa_reply
				fi
				continue
				;;
			vm_mac)
				OUTPUT="VM MAC address not available. VM not running."
				if [ -f /etc/vca_vm_mac ]; then
					if [[ $(ifconfig | egrep 'xenif0|vnet0') ]]; then
						OUTPUT_TMP=$(cat /etc/vca_vm_mac)
							if [ "$OUTPUT_TMP" ]; then
								OUTPUT=$OUTPUT_TMP
							fi
					fi
				fi
				echo $OUTPUT | csa_reply
				;;
			os_shutdown)
				echo "OS Shutdown requested by user" | csa_reply
				halt -p
				;;
			os_reboot)
				echo "OS Reboot requested by user" | csa_reply
				reboot
				;;
		esac
		state_manager "$INTERFACE"
	done
}

get_modules_version() {
        local MOD_VER=""
        case "$(get_os_name)" in
                CentOS)
                        MOD_VER="$(rpm -qa | grep vcass-modules | sed 's/vcass.*.VCA.x86_64-\(.*\).x86_64/\1/')"
                        ;;
                Ubuntu|Debian)
                        MOD_VER="$(dpkg -l | awk '/vcass/ { print $3 }')"
                        ;;
                *)
                        MOD_VER="unknown"
                        ;;
        esac
        echo "$MOD_VER"
}

get_os_name() {
        head -1 /etc/os-release | awk -v FS="(NAME=\"| |\")" '{print $2}'
}

start()
{
	echo "os_ready" > /sys/class/vca/vca/state
	sensors-detect --auto > /dev/null
	listener &
	run_sys_config &
}

stop()
{
	pkill -SIGHUP vca_agent
}

case $1 in
	foreground)
		[[ -e /sys/class/vca/vca/csa_mem ]] || exit 1
		echo os_ready > /sys/class/vca/vca/state || exit 1
		run_sys_config &
		listener
		;;
	start)
		start
		;;
	stop)
		stop
		;;
	listener)
		listener
		;;
esac
