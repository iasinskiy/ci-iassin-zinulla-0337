#!/bin/bash
set -euo pipefail

region=${1:?AWS region required}
log_group=${2:?CloudWatch log group required}
aws_cli=$(command -v aws)

cat > /etc/systemd/system/bike-sharing-logs.service <<EOF
[Unit]
Description=Ship Bike sharing application JSON logs to CloudWatch
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 /opt/bike-sharing/ship-app-logs.py $aws_cli $region $log_group
StateDirectory=bike-sharing-logs
StateDirectoryMode=0700
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable bike-sharing-logs.service
systemctl restart bike-sharing-logs.service
