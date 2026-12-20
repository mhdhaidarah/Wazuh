# Install Wazuh

## Option A One Command Install
```bash
curl -fsSL https://raw.githubusercontent.com/mhdhaidarah/Wazuh/main/install-wazuh.sh | sudo bash
```
At the end it prints the dashboard address, the user `admin` and its password, and saves them to `/root/wazuh-credentials.txt`.

### Show the login again
```bash
sudo cat /root/wazuh-credentials.txt
```

### Install a specific Wazuh version (default: the newest release)
```bash
curl -fsSL https://raw.githubusercontent.com/mhdhaidarah/Wazuh/main/install-wazuh.sh | sudo WAZUH_VERSION=5.0.0 bash
```

### Agents reach the server on another address (public IP or DNS name)
```bash
curl -fsSL https://raw.githubusercontent.com/mhdhaidarah/Wazuh/main/install-wazuh.sh | sudo WAZUH_EXTRA_ADDRESS=wazuh.example.com bash
```

### Uninstall (removes Wazuh and ALL its data)
```bash
curl -fsSL https://raw.githubusercontent.com/mhdhaidarah/Wazuh/main/uninstall-wazuh.sh | sudo bash
```

## Option B Manual Install

### Update
```bash
sudo apt update
sudo apt install -y curl
```

### Download the Wazuh installation assistant
The newest version is at https://github.com/wazuh/wazuh/releases (5.0.0 below: change it if there is a newer one).
```bash
cd ~
curl -sO https://packages.wazuh.com/production/5.x/installation-assistant/wazuh-install-5.0.0.sh
```

### Install everything on this server (indexer + manager + dashboard)
```bash
sudo bash ./wazuh-install-5.0.0.sh -a -id
```
`-a` = all-in-one, `-id` = install the packages it needs.
If agents will reach the server on a public IP or a DNS name, add it:
```bash
sudo bash ./wazuh-install-5.0.0.sh -as wazuh.example.com -a -id
```

### Get the admin password
The installer prints it at the end. To read it again:
```bash
sudo grep '^WAZUH_INDEXER_ADMIN_PASSWORD=' /etc/wazuh-indexer/export/credentials.env | cut -d= -f2-
```

### Put nginx in front of the dashboard
Move the dashboard to 127.0.0.1:8443:
```bash
sudo sed -i -E 's/^server\.host:.*/server.host: 127.0.0.1/; s/^server\.port:.*/server.port: 8443/' /etc/wazuh-dashboard/opensearch_dashboards.yml
sudo systemctl restart wazuh-dashboard
```
Install nginx and give it the dashboard's certificate:
```bash
sudo apt install -y nginx
sudo install -d -m 700 /etc/nginx/ssl
sudo install -m 600 /etc/wazuh-dashboard/certs/dashboard.pem /etc/nginx/ssl/wazuh.pem
sudo install -m 600 /etc/wazuh-dashboard/certs/dashboard-key.pem /etc/nginx/ssl/wazuh-key.pem
sudo rm -f /etc/nginx/sites-enabled/default
sudo nano /etc/nginx/sites-available/wazuh
```
```nginx
server {
    listen 80 default_server;
    server_name _;
    return 301 https://$host$request_uri;
}
server {
    listen 443 ssl default_server;
    server_name _;
    ssl_certificate     /etc/nginx/ssl/wazuh.pem;
    ssl_certificate_key /etc/nginx/ssl/wazuh-key.pem;
    client_max_body_size 100m;
    location / {
        proxy_pass https://127.0.0.1:8443;
        proxy_ssl_verify off;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 300s;
    }
}
```
```bash
sudo ln -s /etc/nginx/sites-available/wazuh /etc/nginx/sites-enabled/wazuh
sudo nginx -t && sudo systemctl reload nginx
```

### Check the services
```bash
sudo systemctl status wazuh-indexer wazuh-manager wazuh-dashboard nginx --no-pager
```

## First Login
### Access using https://<server_ip>
```
User:     admin
Password: (from the step above)
```
The browser warns about the certificate the first time: it is self-signed. Choose **Advanced** -> **Proceed**.

## Firewall ports
| Port | Used for |
|---|---|
| 443/TCP | Dashboard (web, through nginx) |
| 80/TCP | Redirects to https |
| 1514/TCP | Agents send events |
| 1515/TCP | Agent enrollment |
| 1517/TCP | Agent connections (Wazuh 5) |
| 55000/TCP | Wazuh server API |

```bash
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw allow 1514/tcp
sudo ufw allow 1515/tcp
sudo ufw allow 1517/tcp
```

## Add an agent
In the dashboard: **Agents management** -> **Deploy new agent**, choose the OS, and paste the command it gives on the machine to monitor.

## Monitor Desktop, Documents and Downloads (every agent, from one place)
Put the folders in the **group** configuration, not on each endpoint: every agent in the group gets it automatically (within a few minutes, no restart by hand).

In the dashboard: **Agents management** -> **Groups** -> open the group (`default` = every agent, or **Add new group** and assign the agents to it) -> **Files** -> `agent.conf` -> **Edit**. Remove everything in it and paste the block for your agents (both blocks if the group has Windows and Ubuntu agents).

### Windows
```xml
<agent_config os="Windows">
  <syscheck>
    <disabled>no</disabled>
    <directories check_all="yes" realtime="yes" report_changes="yes">C:\Users\*\Desktop</directories>
    <directories check_all="yes" realtime="yes" report_changes="yes">C:\Users\*\Downloads</directories>
    <directories check_all="yes" realtime="yes" report_changes="yes">C:\Users\*\Documents</directories>
  </syscheck>
</agent_config>
```

### Ubuntu
```xml
<agent_config os="Linux">
  <syscheck>
    <disabled>no</disabled>
    <!-- user files -->
    <directories check_all="yes" realtime="yes" report_changes="yes">/home/*/Desktop</directories>
    <directories check_all="yes" realtime="yes" report_changes="yes">/home/*/Downloads</directories>
    <directories check_all="yes" realtime="yes" report_changes="yes">/home/*/Documents</directories>
    <!-- SSH keys: a new authorized key = a new way in -->
    <directories check_all="yes" realtime="yes" report_changes="yes">/root/.ssh</directories>
    <directories check_all="yes" realtime="yes" report_changes="yes">/home/*/.ssh</directories>
    <!-- system settings: users, passwords, sudo, ssh, cron, services -->
    <directories check_all="yes" realtime="yes" report_changes="yes">/etc</directories>
    <directories check_all="yes" realtime="yes" report_changes="yes">/var/spool/cron</directories>
    <!-- programs: a changed binary = possible rootkit/backdoor -->
    <directories check_all="yes" realtime="yes">/usr/bin</directories>
    <directories check_all="yes" realtime="yes">/usr/sbin</directories>
    <directories check_all="yes" realtime="yes">/usr/local/bin</directories>
    <directories check_all="yes" realtime="yes">/usr/local/sbin</directories>
    <directories check_all="yes">/boot</directories>
    <!-- files that change all the time on their own -->
    <ignore>/etc/mtab</ignore>
    <ignore>/etc/resolv.conf</ignore>
    <ignore>/etc/hosts.deny</ignore>
    <ignore>/etc/adjtime</ignore>
    <ignore type="sregex">.log$|.swp$</ignore>
  </syscheck>
</agent_config>
```
**Save**. Each block applies only to agents of that OS; the `*` covers every user profile, including users created later. Programs are watched without `report_changes` (binaries have no readable diff); `/boot` is checked at the scheduled scan only.

| Option | Meaning |
|---|---|
| `check_all="yes"` | hash, size, owner, permissions, dates |
| `realtime="yes"` | alert the moment a file changes (not at the next scan) |
| `report_changes="yes"` | show what changed inside text files (the diff) |

The events appear under **File Integrity Monitoring**. Check on an agent that it received the group file: Windows `C:\Program Files (x86)\ossec-agent\shared\agent.conf`, Linux `/var/ossec/etc/shared/agent.conf`.

## Remove an agent
### Windows (PowerShell as Administrator)
```powershell
Stop-Service WazuhSvc -Force -ErrorAction SilentlyContinue; Get-ItemProperty HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*,HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\* | Where-Object {$_.DisplayName -like "*Wazuh*"} | ForEach-Object { Start-Process msiexec.exe -ArgumentList "/x $($_.PSChildName) /qn /norestart" -Wait }; sc.exe delete WazuhSvc 2>$null; Remove-Item "C:\Program Files (x86)\ossec-agent","C:\Program Files\ossec-agent" -Recurse -Force -ErrorAction SilentlyContinue
```
Stops the service, uninstalls every Wazuh MSI found (silent, no reboot), removes the service if it is left, and deletes the agent folder.

### Ubuntu / Debian
```bash
sudo systemctl disable --now wazuh-agent
sudo apt-get remove --purge -y wazuh-agent
sudo systemctl daemon-reload
sudo rm -rf /var/ossec
sudo rm -f /etc/apt/sources.list.d/wazuh.list
```
The last line removes the Wazuh package repository (skip it to keep it for a later reinstall).

### Then remove it from the server
The agent stays listed as *Disconnected* until it is removed on the server: **Agents management** -> **Summary** -> select the agent -> **Remove**, or on the server:
```bash
sudo /var/ossec/bin/manage_agents -l            # list: find the agent ID
sudo /var/ossec/bin/manage_agents -r 001        # remove agent 001
```

## Change the admin password
12-64 characters, with an upper case letter, a lower case letter, a digit and one of `. , _ + : @ % ^ = ~ -`
```bash
echo 'NewStr0ng.Passw0rd' | sudo bash /usr/share/wazuh-indexer/tools/wazuh-passwords-tool.sh -u admin -p
```
Without `-p` it makes a random password and saves it in `/etc/wazuh-indexer/export/credentials.env`.

## Uninstall (manual)
```bash
sudo bash ./wazuh-install-5.0.0.sh -u
```

Official documentation: https://documentation.wazuh.com/current/quickstart.html
