#!/bin/bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

[[ $EUID -eq 0 ]] || { echo "Run as root: doas bash /home/gluow/ftps-setup.sh" >&2; exit 1; }

echo "==> Installing vsftpd"
xbps-install -Suy vsftpd

echo "==> Creating user ftpuser"
if ! id ftpuser &>/dev/null; then
	useradd -M -d /home/gluow/share -s /usr/bin/nologin ftpuser
fi

echo "==> Preparing /home/gluow/share"
install -d /home/gluow/share
chown ftpuser:gluow /home/gluow/share
chmod 2775 /home/gluow/share
setfacl -m u:ftpuser:--x /home/gluow

echo "==> Generating TLS certificate"
install -d -m 700 /etc/ssl/private
openssl req -x509 -nodes -newkey rsa:3072 -sha256 -days 3650 \
	-keyout /etc/ssl/private/vsftpd.key -out /etc/ssl/certs/vsftpd.crt \
	-subj "/CN=vsftpd $(hostname)" \
	-addext "subjectAltName=DNS:$(hostname),IP:192.168.0.10"
chmod 600 /etc/ssl/private/vsftpd.key
chmod 644 /etc/ssl/certs/vsftpd.crt

echo "==> Writing /etc/vsftpd.conf"
cp -a /etc/vsftpd.conf /etc/vsftpd.conf.orig 2>/dev/null || true
cat >/etc/vsftpd.conf <<'EOF'
listen=YES
listen_ipv6=NO
background=NO

anonymous_enable=NO
local_enable=YES
write_enable=YES
local_umask=002
check_shell=NO

userlist_enable=YES
userlist_deny=NO
userlist_file=/etc/vsftpd.userlist

local_root=/home/gluow/share
chroot_local_user=YES
allow_writeable_chroot=YES
secure_chroot_dir=/var/empty
hide_ids=YES
use_localtime=YES
dirmessage_enable=YES
xferlog_enable=YES
vsftpd_log_file=/var/log/vsftpd.log
log_ftp_protocol=YES

ssl_enable=YES
ssl_tlsv1=NO
ssl_tlsv11=NO
ssl_tlsv12=YES
ssl_tlsv13=YES
force_local_logins_ssl=YES
force_local_data_ssl=YES
ssl_request_cert=NO
require_ssl_reuse=NO
rsa_cert_file=/etc/ssl/certs/vsftpd.crt
rsa_private_key_file=/etc/ssl/private/vsftpd.key
ssl_ciphers=HIGH:!aNULL:!MD5

pasv_enable=YES
pasv_min_port=30000
pasv_max_port=30100
pasv_promiscuous=NO

seccomp_sandbox=NO
EOF

echo ftpuser >/etc/vsftpd.userlist
chmod 644 /etc/vsftpd.userlist

echo "==> Configuring firewall"
if ! grep -q 'allow FTPS from LAN' /etc/nftables.conf; then
	sed -i '/meta l4proto { icmp, icmpv6 } accept/i\
    ip saddr 192.168.0.0/24 tcp dport { 21, 30000-30100 } accept comment "allow FTPS from LAN"' /etc/nftables.conf
fi
nft -c -f /etc/nftables.conf
nft -f /etc/nftables.conf

echo "==> Enabling service"
touch /etc/sv/vsftpd/down
ln -sfn /etc/sv/vsftpd /var/service/vsftpd
for _ in {1..10}; do
	[[ -e /run/runit/supervise.vsftpd/ok ]] && break
	sleep 1
done
sv restart vsftpd
sleep 1
sv status vsftpd || true

echo "==> Setting password for ftpuser"
passwd ftpuser

echo "==> Done."
