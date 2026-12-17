#!/usr/bin/env bash
# Configure the minimal Gate 1 Ubuntu 26.04 rootfs. Runs inside the rootfs build container.
set -euo pipefail

mkdir -p /home/brazo /root /tmp /var/tmp /dev/shm /usr/local/tests /etc/brazo \
    /var/lib/brazo
chmod 0700 /root /home/brazo
chmod 1777 /tmp /var/tmp /dev/shm

# Preserve package-created users/groups and add the normal user brazo (uid 1000).
if ! grep -q '^brazo:' /etc/passwd; then
    awk -F: -v OFS=: 'BEGIN{print "root:x:0:0:root:/root:/bin/bash"}
        $1!="root" && $1!="brazo" && $1!="ubuntu" {print}
        END{print "brazo:x:1000:1000:Brazo Native:/home/brazo:/bin/bash"}' /etc/passwd > /etc/passwd.new
    mv /etc/passwd.new /etc/passwd
fi
if ! grep -q '^brazo:' /etc/group; then
    # Rename the base image's ubuntu group (gid 1000) rather than duplicating gid 1000.
    awk -F: -v OFS=: '$1=="ubuntu" && $3==1000 {print "brazo:x:1000:"; next} $1!="brazo" {print}' \
        /etc/group > /etc/group.new
    mv /etc/group.new /etc/group
fi
if [ "$(awk -F: '$3==1000' /etc/group | wc -l)" -ne 1 ]; then
    echo "error: expected exactly one group with gid 1000" >&2
    cat /etc/group >&2
    exit 1
fi
if [ "$(awk -F: '$3==1000' /etc/passwd | wc -l)" -ne 1 ]; then
    echo "error: expected exactly one user with uid 1000" >&2
    cat /etc/passwd >&2
    exit 1
fi
if ! grep -q '^brazo:' /etc/shadow 2>/dev/null; then
    awk -F: -v OFS=: '$1!="brazo" {print} END{print "brazo:*:19000:0:99999:7:::"}' /etc/shadow 2>/dev/null > /etc/shadow.new || true
    if [[ -s /etc/shadow.new ]]; then mv /etc/shadow.new /etc/shadow; fi
    chmod 0640 /etc/shadow 2>/dev/null || true
fi
chown 1000:1000 /home/brazo
# Docker bind-mounts /etc/hosts, /etc/hostname and /etc/resolv.conf read-only during
# build; stage them here and let image/build-image.sh place them in the exported rootfs.
mkdir -p /etc/brazo/rootfs-etc
printf 'localhost\n' > /etc/brazo/rootfs-etc/hostname
printf '127.0.0.1 localhost localhost.localdomain\n::1 localhost ip6-localhost ip6-loopback\n' > /etc/brazo/rootfs-etc/hosts
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\noptions timeout:1 attempts:2 rotate\n' > /etc/brazo/rootfs-etc/resolv.conf
printf 'passwd: files\ngroup: files\nshadow: files\nhosts: files dns\nnetworks: files\nprotocols: db files\nservices: db files\nethers: db files\nrpc: db files\n' > /etc/nsswitch.conf
printf '# Brazo Native Gate 1 test image profile\n' > /etc/profile
# Locale: glibc 2.43 has built-in C.utf8; provide the common alias too.
if [[ -d /usr/lib/locale ]]; then
    ln -sfn /usr/lib/locale/C.utf8 /usr/lib/locale/C.UTF-8 2>/dev/null || true
fi
# /var/lib/brazo holds the hook's mmap map files (owners, hardlinks), created on demand;
# they must not pre-exist as directories.
chmod 0755 /var/lib/brazo
