#!/bin/bash
install_base_packages
apt-get -y --no-install-recommends install gnupg
assert_ssm_running
curl --fail --silent --show-error --retry 8 \
    https://packages.clickhouse.com/rpm/lts/repodata/repomd.xml.key \
    | gpg --batch --yes --dearmor -o /usr/share/keyrings/clickhouse-keyring.gpg
printf '%s\n' \
    'deb [arch=arm64 signed-by=/usr/share/keyrings/clickhouse-keyring.gpg] https://packages.clickhouse.com/deb lts main' \
    > /etc/apt/sources.list.d/clickhouse.list
apt-get -o Acquire::Retries=5 update
systemctl mask clickhouse-server.service
apt-get -y --no-install-recommends install clickhouse-server
credentials=/var/lib/clickhouse/credentials
install -d -o clickhouse -g clickhouse -m 0700 "$credentials"
writer=$(cat <<'PYTHON'
import hashlib
import json
import os
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

data = json.load(sys.stdin)
directory = Path(sys.argv[1])
cidrs = sys.argv[2:]
user = data["CLICKHOUSE_USER"]
password = data["CLICKHOUSE_PASSWORD"]
if not isinstance(user, str) or not re.fullmatch(r"[a-z][a-z0-9_]*", user) or user == "default":
    sys.exit("Invalid CLICKHOUSE_USER")
if not isinstance(password, str) or len(password) < 12:
    sys.exit("Invalid CLICKHOUSE_PASSWORD")
for key, value in (("CLICKHOUSE_USER", user), ("CLICKHOUSE_PASSWORD", password)):
    path = directory / (key + "_FILE")
    pending = path.with_suffix(".pending")
    pending.write_text(value, encoding="utf-8")
    pending.chmod(0o400)
    os.replace(pending, path)

root = ET.Element("clickhouse")
profiles = ET.SubElement(root, "profiles")
profile = ET.SubElement(profiles, "default")
ET.SubElement(profile, "max_memory_usage").text = "768000000"
users = ET.SubElement(root, "users")
local = ET.SubElement(users, "default")
ET.SubElement(local, "no_password").text = "1"
ET.SubElement(ET.SubElement(local, "networks"), "ip").text = "127.0.0.1"
ET.SubElement(local, "profile").text = "default"
analytics = ET.SubElement(users, user)
ET.SubElement(analytics, "password_sha256_hex").text = hashlib.sha256(password.encode()).hexdigest()
networks = ET.SubElement(analytics, "networks")
for cidr in cidrs:
    ET.SubElement(networks, "ip").text = cidr
ET.SubElement(analytics, "profile").text = "default"
grants = ET.SubElement(analytics, "grants")
ET.SubElement(grants, "query").text = "GRANT SELECT, INSERT, CREATE TABLE ON bike_sharing.events"
ET.SubElement(root, "quotas")
ET.ElementTree(root).write(sys.stdout.buffer, encoding="utf-8", xml_declaration=True)
PYTHON
)
read_secret "$PLATFORM_SECRET_ARN" | runuser -u clickhouse -- python3 -c "$writer" "$credentials" $APP_CIDRS \
    > /etc/clickhouse-server/bike-users.xml
chown root:clickhouse /etc/clickhouse-server/bike-users.xml
chmod 0640 /etc/clickhouse-server/bike-users.xml

cat > /etc/clickhouse-server/config.d/bike-sharing.xml <<XML
<clickhouse>
    <listen_host>127.0.0.1</listen_host>
    <listen_host>$NODE_IP</listen_host>
    <http_port>$CLICKHOUSE_PORT</http_port>
    <tcp_port remove="remove"/>
    <mysql_port remove="remove"/>
    <postgresql_port remove="remove"/>
    <interserver_http_port remove="remove"/>
    <user_directories>
        <users_xml>
            <path>/etc/clickhouse-server/bike-users.xml</path>
        </users_xml>
    </user_directories>
    <max_server_memory_usage>1400000000</max_server_memory_usage>
    <mark_cache_size>67108864</mark_cache_size>
</clickhouse>
XML
chmod 0644 /etc/clickhouse-server/config.d/bike-sharing.xml
systemctl unmask clickhouse-server.service
systemctl enable --now clickhouse-server.service

endpoint="http://127.0.0.1:$CLICKHOUSE_PORT"
for ((attempt = 0; attempt < 60; attempt++)); do
    if curl --fail --silent --max-time 3 "$endpoint/ping" > /dev/null; then
        break
    fi
    sleep 2
done
curl --fail-with-body --silent --show-error --data-binary 'CREATE DATABASE IF NOT EXISTS bike_sharing' "$endpoint/"
curl --fail-with-body --silent --show-error --data-binary "@$assets/clickhouse_schema.sql" "$endpoint/"
