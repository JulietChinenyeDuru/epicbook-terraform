#!/bin/bash
# =============================================================================
# EpicBook — fully automated boot-time deployment script
# All output is logged to /var/log/userdata.log
# =============================================================================

exec > >(tee -a /var/log/userdata.log) 2>&1
set -e

echo "=============================="
echo " EpicBook userdata.sh START"
echo " $(date)"
echo "=============================="

# ─── 1. System update ─────────────────────────────────────────────────────────
echo "[1/12] System update..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get upgrade -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"

# ─── 2. Install dependencies ──────────────────────────────────────────────────
echo "[2/12] Installing packages..."
apt-get install -y git nginx mysql-client curl

# Install Node.js 18.x (LTS) via NodeSource — Ubuntu apt ships an old version
curl -fsSL https://deb.nodesource.com/setup_18.x | bash -
apt-get install -y nodejs

echo "Node: $(node -v)  NPM: $(npm -v)"

# ─── 3. Install pm2 ───────────────────────────────────────────────────────────
echo "[3/12] Installing pm2..."
npm install -g pm2

# ─── 4. Clone repo ────────────────────────────────────────────────────────────
echo "[4/12] Cloning EpicBook repository..."
APP_DIR=/home/ubuntu/theepicbook
git clone https://github.com/pravinmishraaws/theepicbook "$APP_DIR"
chown -R ubuntu:ubuntu "$APP_DIR"

# ─── 5. npm install ───────────────────────────────────────────────────────────
echo "[5/12] Installing Node dependencies..."
cd "$APP_DIR"
npm install --omit=dev

# ─── 6. Configure DB connection ───────────────────────────────────────────────
# The app uses Sequelize with config/config.json.
# Production environment reads JAWSDB_URL (full MySQL connection string).
echo "[6/12] Writing production DB config..."

# Format: mysql://user:pass@host:3306/dbname
JAWSDB_URL="mysql://${db_user}:${db_pass}@${db_host}:3306/${db_name}"

cat > "$APP_DIR/.env" <<EOF
NODE_ENV=production
PORT=8080
JAWSDB_URL=$JAWSDB_URL
EOF

# Also patch config/config.json so production block uses JAWSDB_URL
# (repo already has this set — keeping it explicit for clarity)
cat > "$APP_DIR/config/config.json" <<'CONFIGEOF'
{
  "development": {
    "username": "root",
    "password": "demo1234",
    "database": "bookstore",
    "host": "127.0.0.1",
    "dialect": "mysql"
  },
  "test": {
    "username": "root",
    "password": null,
    "database": "database_test",
    "host": "127.0.0.1",
    "dialect": "mysql"
  },
  "production": {
    "use_env_variable": "JAWSDB_URL",
    "dialect": "mysql"
  }
}
CONFIGEOF

chown ubuntu:ubuntu "$APP_DIR/.env" "$APP_DIR/config/config.json"

# ─── 7. Wait for RDS to be reachable ──────────────────────────────────────────
echo "[7/12] Waiting for RDS to accept connections..."
MAX_RETRIES=30
RETRIES=0
until mysql -h "${db_host}" -u "${db_user}" -p"${db_pass}" -e "SELECT 1;" 2>/dev/null; do
  RETRIES=$((RETRIES + 1))
  if [ "$RETRIES" -ge "$MAX_RETRIES" ]; then
    echo "ERROR: RDS not reachable after $((MAX_RETRIES * 10)) seconds. Exiting."
    exit 1
  fi
  echo "  RDS not ready yet (attempt $RETRIES/$MAX_RETRIES) — retrying in 10s..."
  sleep 10
done
echo "RDS is reachable!"

# ─── 8. Initialize DB schema and seed data ────────────────────────────────────
echo "[8/12] Running schema and seed SQL files..."

# Create DB if it doesn't exist yet (RDS db_name creates it, but belt-and-suspenders)
mysql -h "${db_host}" -u "${db_user}" -p"${db_pass}" \
  -e "CREATE DATABASE IF NOT EXISTS \`${db_name}\`;"

mysql -h "${db_host}" -u "${db_user}" -p"${db_pass}" "${db_name}" \
  < "$APP_DIR/db/BuyTheBook_Schema.sql"

mysql -h "${db_host}" -u "${db_user}" -p"${db_pass}" "${db_name}" \
  < "$APP_DIR/db/author_seed.sql"

mysql -h "${db_host}" -u "${db_user}" -p"${db_pass}" "${db_name}" \
  < "$APP_DIR/db/books_seed.sql"

echo "Schema and seed data loaded."

# ─── 9. Start app with pm2 ────────────────────────────────────────────────────
echo "[9/12] Starting app with pm2..."
cd "$APP_DIR"

# Load .env vars into environment for pm2
export $(grep -v '^#' .env | xargs)

# Run as ubuntu user so pm2 home is correct
sudo -u ubuntu bash -c "
  cd $APP_DIR
  export $(grep -v '^#' $APP_DIR/.env | xargs)
  pm2 start npm --name epicbook -- start
"

# ─── 10. pm2 startup on reboot ────────────────────────────────────────────────
echo "[10/12] Configuring pm2 startup..."
# Generate startup script for ubuntu user
PM2_STARTUP=$(sudo -u ubuntu pm2 startup systemd -u ubuntu --hp /home/ubuntu | grep "sudo env" | tail -1)
echo "Running: $PM2_STARTUP"
eval "$PM2_STARTUP" || true
sudo -u ubuntu pm2 save

# ─── 11. Configure nginx reverse proxy ────────────────────────────────────────
echo "[11/12] Configuring nginx..."
rm -f /etc/nginx/sites-enabled/default

cat > /etc/nginx/sites-available/epicbook <<'NGINXEOF'
server {
    listen 80;
    server_name _;

    location / {
        proxy_pass         http://localhost:8080;
        proxy_http_version 1.1;
        proxy_set_header   Upgrade $http_upgrade;
        proxy_set_header   Connection 'upgrade';
        proxy_set_header   Host $host;
        proxy_set_header   X-Real-IP $remote_addr;
        proxy_set_header   X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_cache_bypass $http_upgrade;
    }
}
NGINXEOF

ln -sf /etc/nginx/sites-available/epicbook /etc/nginx/sites-enabled/epicbook
nginx -t
systemctl enable nginx
systemctl restart nginx

# ─── 12. Final health check ───────────────────────────────────────────────────
echo "[12/12] Waiting for app to be healthy..."
sleep 5
HTTP_CODE=$(curl -s -o /dev/null -w "%%{http_code}" http://localhost:8080 || echo "000")
echo "App health check HTTP status: $HTTP_CODE"

echo "=============================="
echo " EpicBook userdata.sh DONE"
echo " $(date)"
echo "=============================="
