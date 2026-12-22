#!/bin/bash
# usage: sudo bash rollback.sh   (restores the xesnap that install.sh xesnap replaced; reboot after)
exec bash "$(dirname "$0")/install.sh" rollback
