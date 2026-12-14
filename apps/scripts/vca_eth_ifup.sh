#!/bin/sh
#
# Intel VCA Software Stack (VCASS)
#
# Copyright(c) 2015 Intel Corporation.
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

# Preserve the original DEVPATH and CARD CPU entry points.
case $# in
    1) exec /usr/sbin/vca-net --devpath "$1" ;;
    2) exec /usr/sbin/vca-net "$1" "$2" ;;
    *) echo "Usage: $0 DEVPATH | CARD CPU" >&2; exit 2 ;;
esac
