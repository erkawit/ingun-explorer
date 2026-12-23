#!/bin/bash
# Starts the servers that test/network_test.dart talks to. Linux only, needs
# samba, vsftpd, proftpd-core, proftpd-mod-crypto and
# `pip install pyftpdlib pyopenssl`. Debian's vsftpd and proftpd packages
# conflict, so set VSFTPD to an unpacked vsftpd binary.
set -e
D=${1:-/tmp/ingun-servers}
mkdir -p "$D"/{ftp,smb,state,music}
[ -f "$D/cert.pem" ] || openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=localhost \
  -keyout "$D/key.pem" -out "$D/crt.pem" 2>/dev/null && cat "$D/key.pem" "$D/crt.pem" > "$D/cert.pem"
cat > "$D/smb.conf" <<C
[global]
  smb ports = 4445
  bind interfaces only = yes
  interfaces = lo
  private dir = $D/state
  lock directory = $D/state
  state directory = $D/state
  cache directory = $D/state
  pid directory = $D/state
  ncalrpc dir = $D/state/rpc
  log file = $D/smb.log
  passdb backend = smbpasswd:$D/state/passwd
  security = user
  server role = standalone server
  server min protocol = SMB2
  map to guest = Bad User
[share]
  path = $D/smb
  read only = no
  force user = root
  guest ok = yes
[รูปภาพ]
  comment = รูปถ่ายของครอบครัว
  path = $D/music
  read only = no
  force user = root
[C$]
  path = $D/music
[backup$]
  path = $D/music
[accounts]
  comment = Accounting only
  path = $D/music
  valid users = root
[D$]
  path = $D/music
  valid users = root
[printer]
  path = $D/state
  printable = yes
C
id ingun >/dev/null 2>&1 || useradd -M -s /usr/sbin/nologin ingun
printf 'secret\nsecret\n' | smbpasswd -c "$D/smb.conf" -a -s ingun
smbd -D -s "$D/smb.conf"
nohup python3 "$(dirname "$0")/ftp.py" "$D/ftp" "$D/cert.pem" > "$D/ftp.log" 2>&1 &
sleep 2

# A second FTPS server that only knows LIST.
id ftpu >/dev/null 2>&1 || useradd -m ftpu
echo 'ftpu:secret' | chpasswd
mkdir -p /var/run/vsftpd/empty
cat > "$D/vsftpd.conf" <<C
listen=YES
listen_port=2123
background=YES
anonymous_enable=NO
local_enable=YES
write_enable=YES
utf8_filesystem=YES
ssl_enable=YES
force_local_data_ssl=YES
force_local_logins_ssl=YES
require_ssl_reuse=NO
rsa_cert_file=$D/crt.pem
rsa_private_key_file=$D/key.pem
secure_chroot_dir=/var/run/vsftpd/empty
pam_service_name=vsftpd
ssl_ciphers=HIGH
C
cat > /etc/pam.d/vsftpd <<C
@include common-account
@include common-session
@include common-auth
C
chown root "$D/vsftpd.conf"
"${VSFTPD:-vsftpd}" "$D/vsftpd.conf"

# A third one, which closes its data connections differently. From 1.3.9 on,
# its LIST and transfer commands are modules of their own.
MODS=
for m in ls xfer; do [ -f /usr/lib/proftpd/mod_$m.so ] && MODS+="LoadModule mod_$m.c"$'\n'; done
cat > "$D/proftpd.conf" <<C
ServerName test
ServerType standalone
Port 2124
DefaultAddress 127.0.0.1
User proftpd
Group nogroup
PidFile $D/proftpd.pid
ScoreboardFile none
RequireValidShell off
ModulePath /usr/lib/proftpd
LoadModule mod_tls.c
$MODS
AllowOverwrite on
AllowStoreRestart on
TLSEngine on
TLSRequired on
TLSRSACertificateFile $D/crt.pem
TLSRSACertificateKeyFile $D/key.pem
TLSOptions NoSessionReuseRequired
UseReverseDNS off
TimeoutLinger 2
TimesGMT on
C
proftpd -c "$D/proftpd.conf"
