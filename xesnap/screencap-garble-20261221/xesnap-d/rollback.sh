#!/bin/bash
# usage: sudo bash rollback.sh xesnap|accel
exec bash "$(dirname "$0")/install.sh" "rollback-${1:?xesnap or accel}"
