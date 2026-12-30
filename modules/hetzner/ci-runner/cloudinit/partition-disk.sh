#!/bin/bash
# Splits the server's disk on first boot: the system partition stops at 40 GB and the space
# after it becomes the partition "ci-runner-incus", which Incus takes as its storage pool.
#
# Cloud-init runs it on every boot, and every run is safe: it only grows the system partition
# into free space and adds a partition in free space, never shrinks, moves or formats one, and
# each step looks at the disk first. A finished disk is left as it is, and an interrupted run
# is completed by the next boot.
set -euo pipefail

system_bytes=40000000000
pool_label=ci-runner-incus

fail() {
  echo "partition-disk: $*" >&2
  exit 1
}

system=$(findmnt --noheadings --output SOURCE /)
disk=/dev/$(lsblk --noheadings --nodeps --output PKNAME "$system")
number=$(<"/sys/class/block/${system##*/}/partition")

# The kernel refuses to reread the table of a mounted disk, so sfdisk only writes it and partx
# tells the kernel what changed.
write_table() {
  sfdisk --quiet --no-reread --no-tell-kernel "$@" "$disk"
  partx --update "$disk"
}

if ! lsblk --noheadings --output PARTLABEL "$disk" | grep -qx "$pool_label"; then
  size=$(lsblk --noheadings --nodeps --bytes --output SIZE "$system")
  ((size <= system_bytes)) ||
    fail "$system already holds $size bytes, more than $system_bytes; nothing was changed"
  if ((size < system_bytes)); then
    printf ', %d\n' "$((system_bytes / 512))" | write_table --partno "$number"
  fi
  printf 'type=linux, name=%s\n' "$pool_label" | write_table --append
fi

# Does nothing when the filesystem already fills its partition.
resize2fs "$system"
