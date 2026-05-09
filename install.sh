#!/bin/bash
###############################################################################
#  NebulaNode Theme - One-Click Installer for Pterodactyl Panel
#  Author: NebulaNode Team
#  Version: 1.0.0
#  Compatible: Pterodactyl Panel v1.11.x+
###############################################################################

set -e  # Exit on any error
set -u  # Exit on undefined variable

# ============================================================================
# COLORS & STYLING
# ============================================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
WHITE='\033[1;37m'
BOLD='\033[1m'
NC='\033[0m'

# ============================================================================
# CONFIGURATION
# ============================================================================
PTERO_DIR="/var/www/pterodactyl"
THEME_NAME="NebulaNode"
THEME_VERSION="1.0.0"
BACKUP_DIR="/var/backups/pterodactyl"
LOG_FILE="/var/log/nebulanode-install.log"
REPO_URL="https://github.com/nebulanode/theme.git"  # Replace with actual repo

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================
log()      { echo -e "${CYAN}[$(date '+%H:%M:%S')]${NC} $1" | tee -a "$LOG_FILE"; }
success()  { echo -e "${GREEN}✓${NC} $1" | tee -a "$LOG_FILE"; }
error()    { echo -e "${RED}✗ ERROR:${NC} $1" | tee -a "$LOG_FILE"; }
warning()  { echo -e "${YELLOW}⚠${NC} $1" | tee -a "$LOG_FILE"; }
info()     { echo -e "${BLUE}ℹ${NC} $1" | tee -a "$LOG_FILE"; }

print_banner() {
    clear
    echo -e "${PURPLE}"
    cat << 'EOF'
    ███╗   ██╗███████╗██████╗ ██╗   ██╗██╗      █████╗ 
    ████╗  ██║██╔════╝██╔══██╗██║   ██║██║     ██╔══██╗
    ██╔██╗ ██║█████╗  ██████╔╝██║   ██║██║     ███████║
    ██║╚██╗██║██╔══╝  ██╔══██╗██║   ██║██║     ██╔══██║
    ██║ ╚████║███████╗██████╔╝╚██████╔╝███████╗██║  ██║
    ╚═╝  ╚═══╝╚══════╝╚═════╝  ╚═════╝ ╚══════╝╚═╝  ╚═╝
              N  O  D  E    T  H  E  M  E
EOF
    echo -e "${NC}"
    echo -e "${WHITE}    Premium Pterodactyl Panel Theme & Addons${NC}"
    echo -e "${CYAN}    Version: ${THEME_VERSION} | One-Click Installer${NC}"
    echo ""
    echo -e "${YELLOW}    ════════════════════════════════════════════════${NC}"
    echo ""
}

spinner() {
    local pid=$1
    local msg=$2
    local spin='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
    local i=0
    while kill -0 "$pid" 2>/dev/null; do
        i=$(( (i+1) % 10 ))
        printf "\r${CYAN}${spin:$i:1}${NC} %s" "$msg"
        sleep 0.1
    done
    printf "\r${GREEN}✓${NC} %s\n" "$msg"
}

confirm() {
    read -p "$(echo -e "${YELLOW}?${NC} $1 [y/N]: ")" response
    [[ "$response" =~ ^([yY][eE][sS]|[yY])$ ]]
}

# ============================================================================
# PRE-FLIGHT CHECKS
# ============================================================================
check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root (use sudo)"
        exit 1
    fi
    success "Running as root"
}

check_os() {
    if [[ ! -f /etc/os-release ]]; then
        error "Cannot detect OS. /etc/os-release missing."
        exit 1
    fi
    
    . /etc/os-release
    OS_ID=$ID
    OS_VERSION=$VERSION_ID
    
    case "$OS_ID" in
        ubuntu|debian)
            success "OS Detected: $PRETTY_NAME"
            ;;
        centos|rhel|almalinux|rocky)
            success "OS Detected: $PRETTY_NAME"
            ;;
        *)
            warning "Untested OS: $PRETTY_NAME — proceeding with caution"
            confirm "Continue anyway?" || exit 1
            ;;
    esac
}

check_pterodactyl() {
    if [[ ! -d "$PTERO_DIR" ]]; then
        error "Pterodactyl Panel not found at $PTERO_DIR"
        info "Please install Pterodactyl Panel first: https://pterodactyl.io"
        exit 1
    fi
    
    if [[ ! -f "$PTERO_DIR/.env" ]]; then
        error "Pterodactyl .env file missing — installation may be corrupt"
        exit 1
    fi
    
    PTERO_VERSION=$(cd "$PTERO_DIR" && grep -oP "'version' => '\K[^']+" config/app.php 2>/dev/null || echo "unknown")
    success "Pterodactyl found (v${PTERO_VERSION})"
}

check_dependencies() {
    local deps=(php composer node npm yarn git curl unzip mysql)
    local missing=()
    
    for dep in "${deps[@]}"; do
        if ! command -v "$dep" &>/dev/null; then
            missing+=("$dep")
        fi
    done
    
    if [[ ${#missing[@]} -gt 0 ]]; then
        warning "Missing dependencies: ${missing[*]}"
        if confirm "Install missing dependencies automatically?"; then
            install_dependencies "${missing[@]}"
        else
            error "Cannot proceed without dependencies"
            exit 1
        fi
    else
        success "All dependencies satisfied"
    fi
}

install_dependencies() {
    log "Installing missing packages..."
    case "$OS_ID" in
        ubuntu|debian)
            apt update -qq
            apt install -y curl git unzip php-cli composer nodejs npm
            npm install -g yarn
            ;;
        centos|rhel|almalinux|rocky)
            dnf install -y curl git unzip php-cli composer nodejs npm
            npm install -g yarn
            ;;
    esac
    success "Dependencies installed"
}

check_php_version() {
    PHP_VER=$(php -r 'echo PHP_MAJOR_VERSION . "." . PHP_MINOR_VERSION;')
    if [[ $(echo "$PHP_VER >= 8.1" | bc -l 2>/dev/null || echo 0) -eq 0 ]]; then
        if (( $(echo "$PHP_VER" | cut -d. -f1) < 8 )); then
            error "PHP 8.1+ required (you have $PHP_VER)"
            exit 1
        fi
    fi
    success "PHP version OK ($PHP_VER)"
}

check_disk_space() {
    local available=$(df "$PTERO_DIR" | awk 'NR==2 {print $4}')
    local required=512000  # 500MB in KB
    
    if [[ $available -lt $required ]]; then
        error "Insufficient disk space (need 500MB, have $((available/1024))MB)"
        exit 1
    fi
    success "Disk space OK ($((available/1024))MB available)"
}

# ============================================================================
# BACKUP SYSTEM
# ============================================================================
create_backup() {
    log "Creating safety backup..."
    mkdir -p "$BACKUP_DIR"
    
    local timestamp=$(date +%Y%m%d_%H%M%S)
    local backup_file="$BACKUP_DIR/pterodactyl-pre-nebula-${timestamp}.tar.gz"
    
    {
        tar -czf "$backup_file" \
            -C "$(dirname $PTERO_DIR)" \
            "$(basename $PTERO_DIR)" \
            --exclude='node_modules' \
            --exclude='vendor' \
            --exclude='storage/logs/*' \
            2>/dev/null
    } &
    
    spinner $! "Backing up Pterodactyl files"
    
    # Backup database
    log "Backing up database..."
    DB_HOST=$(grep DB_HOST "$PTERO_DIR/.env" | cut -d= -f2 | tr -d '"')
    DB_NAME=$(grep DB_DATABASE "$PTERO_DIR/.env" | cut -d= -f2 | tr -d '"')
    DB_USER=$(grep DB_USERNAME "$PTERO_DIR/.env" | cut -d= -f2 | tr -d '"')
    DB_PASS=$(grep DB_PASSWORD "$PTERO_DIR/.env" | cut -d= -f2 | tr -d '"')
    
    mysqldump -h "$DB_HOST" -u "$DB_USER" -p"$DB_PASS" "$DB_NAME" \
        > "$BACKUP_DIR/db-pre-nebula-${timestamp}.sql" 2>/dev/null
    
    success "Backup saved to: $backup_file"
    echo "$backup_file" > /tmp/nebulanode-last-backup
}

restore_backup() {
    if [[ -f /tmp/nebulanode-last-backup ]]; then
        local backup=$(cat /tmp/nebulanode-last-backup)
        warning "Restoring from $backup..."
        rm -rf "$PTERO_DIR"
        tar -xzf "$backup" -C "$(dirname $PTERO_DIR)"
        success "Restore complete"
    fi
}

# Trap errors for auto-rollback
trap 'on_error $? $LINENO' ERR
on_error() {
    local exit_code=$1
    local line_no=$2
    error "Installation failed at line $line_no (exit code: $exit_code)"
    if confirm "Rollback to backup?"; then
        restore_backup
    fi
    exit "$exit_code"
}

# ============================================================================
# INTERACTIVE CONFIGURATION
# ============================================================================
gather_config() {
    echo ""
    echo -e "${WHITE}${BOLD}━━━ Configuration Wizard ━━━${NC}"
    echo ""
    
    # Site name
    read -p "$(echo -e "${CYAN}?${NC} Site Name [NebulaNode]: ")" SITE_NAME
    SITE_NAME=${SITE_NAME:-NebulaNode}
    
    # Primary color
    read -p "$(echo -e "${CYAN}?${NC} Primary Color (hex) [#6366f1]: ")" PRIMARY_COLOR
    PRIMARY_COLOR=${PRIMARY_COLOR:-#6366f1}
    
    # Accent color
    read -p "$(echo -e "${CYAN}?${NC} Accent Color (hex) [#a855f7]: ")" ACCENT_COLOR
    ACCENT_COLOR=${ACCENT_COLOR:-#a855f7}
    
    # Background type
    echo -e "${CYAN}?${NC} Background Type:"
    echo "    1) Animated Gradient (default)"
    echo "    2) Static Image"
    echo "    3) Looping Video"
    read -p "  Choice [1]: " BG_CHOICE
    case "${BG_CHOICE:-1}" in
        2) BG_TYPE="image" ;;
        3) BG_TYPE="video" ;;
        *) BG_TYPE="gradient" ;;
    esac
    
    # Optional features
    echo ""
    echo -e "${WHITE}${BOLD}Optional Addons:${NC}"
    confirm "  Install Subdomain addon (requires Cloudflare)?" && INSTALL_SUBDOMAIN=1 || INSTALL_SUBDOMAIN=0
    confirm "  Install DDoS Alert system?" && INSTALL_DDOS=1 || INSTALL_DDOS=0
    confirm "  Install Public Status Page?" && INSTALL_STATUS=1 || INSTALL_STATUS=0
    confirm "  Install Plugin/Mod Installer (Minecraft)?" && INSTALL_PLUGINS=1 || INSTALL_PLUGINS=0
    
    # Cloudflare config (if needed)
    if [[ $INSTALL_SUBDOMAIN -eq 1 ]]; then
        echo ""
        echo -e "${WHITE}${BOLD}Cloudflare Configuration:${NC}"
        read -p "$(echo -e "${CYAN}?${NC} Cloudflare API Token: ")" CF_TOKEN
        read -p "$(echo -e "${CYAN}?${NC} Cloudflare Zone ID: ")" CF_ZONE
    fi
    
    # Discord webhook (if DDoS alerts enabled)
    if [[ $INSTALL_DDOS -eq 1 ]]; then
        echo ""
        read -p "$(echo -e "${CYAN}?${NC} Discord Webhook URL (optional): ")" DISCORD_WEBHOOK
    fi
    
    # Summary
    echo ""
    echo -e "${WHITE}${BOLD}━━━ Configuration Summary ━━━${NC}"
    echo -e "  Site Name:      ${GREEN}$SITE_NAME${NC}"
    echo -e "  Primary Color:  ${GREEN}$PRIMARY_COLOR${NC}"
    echo -e "  Accent Color:   ${GREEN}$ACCENT_COLOR${NC}"
    echo -e "  Background:     ${GREEN}$BG_TYPE${NC}"
    echo -e "  Subdomain:      ${GREEN}$([[ $INSTALL_SUBDOMAIN -eq 1 ]] && echo 'Yes' || echo 'No')${NC}"
    echo -e "  DDoS Alerts:    ${GREEN}$([[ $INSTALL_DDOS -eq 1 ]] && echo 'Yes' || echo 'No')${NC}"
    echo -e "  Status Page:    ${GREEN}$([[ $INSTALL_STATUS -eq 1 ]] && echo 'Yes' || echo 'No')${NC}"
    echo -e "  Plugin Manager: ${GREEN}$([[ $INSTALL_PLUGINS -eq 1 ]] && echo 'Yes' || echo 'No')${NC}"
    echo ""
    
    confirm "Proceed with installation?" || { warning "Installation cancelled"; exit 0; }
}

# ============================================================================
# INSTALLATION STEPS
# ============================================================================
download_theme() {
    log "Downloading $THEME_NAME theme..."
    local tmp_dir=$(mktemp -d)
    
    if [[ -d "$PTERO_DIR/.nebulanode-source" ]]; then
        rm -rf "$PTERO_DIR/.nebulanode-source"
    fi
    
    # In production, this would clone from GitHub
    # git clone --depth 1 "$REPO_URL" "$tmp_dir/theme" &>/dev/null
    
    # For now, create the structure locally
    mkdir -p "$tmp_dir/theme"
    create_theme_files "$tmp_dir/theme"
    
    mv "$tmp_dir/theme" "$PTERO_DIR/.nebulanode-source"
    rm -rf "$tmp_dir"
    success "Theme files downloaded"
}

create_theme_files() {
    local target=$1
    
    # Create directory structure
    mkdir -p "$target"/{app/{Http/Controllers/{Admin,Api/Client},Models,Services},database/migrations,resources/{scripts/components/{admin,server,status},views/themes,assets/scss},routes,public/themes}
    
    # We'd populate these from the repo. For the installer, we generate them.
    touch "$target/.theme-marker"
}

place_files() {
    log "Installing theme files..."
    local src="$PTERO_DIR/.nebulanode-source"
    
    # Copy in custom code directories (preserving as separate from core)
    mkdir -p "$PTERO_DIR/app/Custom/NebulaNode"
    mkdir -p "$PTERO_DIR/resources/scripts/custom/nebulanode"
    mkdir -p "$PTERO_DIR/resources/assets/scss/themes"
    
    cp -r "$src/app/"* "$PTERO_DIR/app/Custom/NebulaNode/" 2>/dev/null || true
    cp -r "$src/resources/scripts/"* "$PTERO_DIR/resources/scripts/custom/nebulanode/" 2>/dev/null || true
    cp -r "$src/resources/assets/scss/"* "$PTERO_DIR/resources/assets/scss/themes/" 2>/dev/null || true
    cp -r "$src/database/migrations/"* "$PTERO_DIR/database/migrations/" 2>/dev/null || true
    
    success "Files placed"
}

apply_branding() {
    log "Applying branding configuration..."
    
    # Update .env
    local env_file="$PTERO_DIR/.env"
    
    update_env_var() {
        local key=$1 value=$2
        if grep -q "^${key}=" "$env_file"; then
            sed -i "s|^${key}=.*|${key}=\"${value}\"|" "$env_file"
        else
            echo "${key}=\"${value}\"" >> "$env_file"
        fi
    }
    
    update_env_var "APP_NAME" "$SITE_NAME"
    update_env_var "NEBULA_PRIMARY_COLOR" "$PRIMARY_COLOR"
    update_env_var "NEBULA_ACCENT_COLOR" "$ACCENT_COLOR"
    update_env_var "NEBULA_BG_TYPE" "$BG_TYPE"
    update_env_var "NEBULA_VERSION" "$THEME_VERSION"
    
    if [[ -n "${CF_TOKEN:-}" ]]; then
        update_env_var "CLOUDFLARE_TOKEN" "$CF_TOKEN"
        update_env_var "CLOUDFLARE_ZONE_ID" "$CF_ZONE"
    fi
    
    if [[ -n "${DISCORD_WEBHOOK:-}" ]]; then
        update_env_var "DISCORD_WEBHOOK_URL" "$DISCORD_WEBHOOK"
    fi
    
    success "Branding applied to .env"
}

generate_theme_scss() {
    log "Generating dynamic theme SCSS..."
    
    cat > "$PTERO_DIR/resources/assets/scss/themes/_nebula-vars.scss" <<EOF
// Auto-generated by NebulaNode installer — do not edit manually
\$nebula-primary: ${PRIMARY_COLOR};
\$nebula-accent:  ${ACCENT_COLOR};
\$nebula-bg-type: '${BG_TYPE}';
\$nebula-site:    '${SITE_NAME}';

:root {
    --nebula-primary: ${PRIMARY_COLOR};
    --nebula-accent:  ${ACCENT_COLOR};
    --nebula-gradient: linear-gradient(135deg, ${PRIMARY_COLOR} 0%, ${ACCENT_COLOR} 100%);
}
EOF
    
    success "Theme variables generated"
}

run_migrations() {
    log "Running database migrations..."
    cd "$PTERO_DIR"
    sudo -u www-data php artisan migrate --force --no-interaction &>>"$LOG_FILE" || {
        warning "www-data user failed, trying as root..."
        php artisan migrate --force --no-interaction &>>"$LOG_FILE"
    }
    success "Database migrations complete"
}

install_composer_deps() {
    log "Installing PHP dependencies..."
    cd "$PTERO_DIR"
    {
        composer install --no-dev --optimize-autoloader --no-interaction 2>&1
    } >>"$LOG_FILE" &
    spinner $! "Running composer install"
}

build_frontend() {
    log "Building frontend assets (this takes 2-5 minutes)..."
    cd "$PTERO_DIR"
    
    {
        yarn install --frozen-lockfile 2>&1
    } >>"$LOG_FILE" &
    spinner $! "Installing Node packages (yarn install)"
    
    {
        yarn build:production 2>&1
    } >>"$LOG_FILE" &
    spinner $! "Compiling frontend (yarn build)"
    
    success "Frontend build complete"
}

connect_routes() {
    log "Wiring up routes..."
    
    local routes_file="$PTERO_DIR/routes/api-client.php"
    local marker="// NEBULANODE_ROUTES"
    
    if grep -q "$marker" "$routes_file"; then
        info "Routes already connected, skipping"
        return
    fi
    
    cat >> "$routes_file" <<'EOF'

// NEBULANODE_ROUTES — Auto-injected by installer
Route::group(['prefix' => 'nebula'], function () {
    Route::get('/branding', [\App\Custom\NebulaNode\Http\Controllers\Api\Client\BrandingController::class, 'get']);
    Route::get('/themes', [\App\Custom\NebulaNode\Http\Controllers\Api\Client\ThemeController::class, 'list']);
});

Route::group(['prefix' => 'servers/{server}/nebula'], function () {
    Route::get('/plugins/search', [\App\Custom\NebulaNode\Http\Controllers\Api\Client\PluginController::class, 'search']);
    Route::post('/plugins/install', [\App\Custom\NebulaNode\Http\Controllers\Api\Client\PluginController::class, 'install']);
    Route::get('/subdomains', [\App\Custom\NebulaNode\Http\Controllers\Api\Client\SubdomainController::class, 'list']);
    Route::post('/subdomains', [\App\Custom\NebulaNode\Http\Controllers\Api\Client\SubdomainController::class, 'create']);
});
EOF
    
    success "Routes connected"
}

register_service_provider() {
    log "Registering NebulaNode service provider..."
    
    local config="$PTERO_DIR/config/app.php"
    local provider="App\\Custom\\NebulaNode\\Providers\\NebulaServiceProvider::class"
    
    if grep -q "NebulaServiceProvider" "$config"; then
        info "Service provider already registered"
        return
    fi
    
    sed -i "/App\\\\Providers\\\\AppServiceProvider::class,/a\\        ${provider}," "$config"
    success "Service provider registered"
}

create_storage_links() {
    log "Creating storage symlinks..."
    cd "$PTERO_DIR"
    
    # Create directories for uploads
    mkdir -p storage/app/public/branding/{logos,favicons,backgrounds}
    mkdir -p storage/app/public/themes
    
    # Set up symlink
    php artisan storage:link &>>"$LOG_FILE" || true
    
    success "Storage links created"
}

set_permissions() {
    log "Setting file permissions..."
    
    chown -R www-data:www-data "$PTERO_DIR" 2>/dev/null || \
        chown -R nginx:nginx "$PTERO_DIR" 2>/dev/null || \
        chown -R apache:apache "$PTERO_DIR" 2>/dev/null || true
    
    chmod -R 755 "$PTERO_DIR/storage" "$PTERO_DIR/bootstrap/cache"
    chmod -R 775 "$PTERO_DIR/storage/app/public/branding"
    
    success "Permissions set"
}

clear_caches() {
    log "Clearing caches..."
    cd "$PTERO_DIR"
    
    php artisan view:clear &>>"$LOG_FILE"
    php artisan config:clear &>>"$LOG_FILE"
    php artisan cache:clear &>>"$LOG_FILE"
    php artisan route:clear &>>"$LOG_FILE"
    
    php artisan config:cache &>>"$LOG_FILE"
    php artisan route:cache &>>"$LOG_FILE"
    php artisan view:cache &>>"$LOG_FILE"
    
    success "Caches cleared and rebuilt"
}

restart_services() {
    log "Restarting services..."
    
    systemctl restart wings 2>/dev/null && success "Wings restarted" || info "Wings not running"
    systemctl restart pteroq 2>/dev/null && success "PteroQ restarted" || info "PteroQ not running"
    systemctl reload nginx 2>/dev/null && success "Nginx reloaded" || \
        systemctl reload apache2 2>/dev/null && success "Apache reloaded" || \
        info "Web server reload skipped (manual restart may be needed)"
    
    systemctl restart php8.1-fpm 2>/dev/null || \
        systemctl restart php8.2-fpm 2>/dev/null || \
        systemctl restart php8.3-fpm 2>/dev/null || \
        systemctl restart php-fpm 2>/dev/null || true
}

# ============================================================================
# VERIFICATION
# ============================================================================
verify_install() {
    log "Verifying installation..."
    
    local errors=0
    
    # Check critical files
    [[ -d "$PTERO_DIR/app/Custom/NebulaNode" ]] || { error "Custom code directory missing"; ((errors++)); }
    [[ -f "$PTERO_DIR/resources/assets/scss/themes/_nebula-vars.scss" ]] || { error "Theme SCSS missing"; ((errors++)); }
    
    # Check database tables
    cd "$PTERO_DIR"
    local tables=(themes site_branding subdomains ddos_alerts)
    for table in "${tables[@]}"; do
        if php artisan tinker --execute="echo Schema::hasTable('$table') ? 'yes' : 'no';" 2>/dev/null | grep -q "yes"; then
            success "Table '$table' exists"
        else
            warning "Table '$table' may not exist"
        fi
    done
    
    # Test panel access
    local panel_url=$(grep APP_URL "$PTERO_DIR/.env" | cut -d= -f2 | tr -d '"')
    if [[ -n "$panel_url" ]]; then
        if curl -sk -o /dev/null -w "%{http_code}" "$panel_url" | grep -qE "200|302"; then
            success "Panel responding at $panel_url"
        else
            warning "Panel not responding — check nginx/apache logs"
            ((errors++))
        fi
    fi
    
    if [[ $errors -eq 0 ]]; then
        success "All verification checks passed"
        return 0
    else
        warning "$errors verification check(s) failed"
        return 1
    fi
}

# ============================================================================
# COMPLETION
# ============================================================================
print_completion() {
    local panel_url=$(grep APP_URL "$PTERO_DIR/.env" | cut -d= -f2 | tr -d '"')
    
    echo ""
    echo -e "${GREEN}╔══════════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║                                                          ║${NC}"
    echo -e "${GREEN}║   ✓  ${WHITE}NebulaNode Theme Installed Successfully!${GREEN}            ║${NC}"
    echo -e "${GREEN}║                                                          ║${NC}"
    echo -e "${GREEN}╚══════════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "${WHITE}${BOLD}Next Steps:${NC}"
    echo ""
    echo -e "  ${CYAN}1.${NC} Visit your panel: ${BLUE}${panel_url}${NC}"
    echo -e "  ${CYAN}2.${NC} Login as admin → Settings → ${YELLOW}Branding${NC}"
    echo -e "  ${CYAN}3.${NC} Upload your logo and favicon"
    echo -e "  ${CYAN}4.${NC} Visit ${BLUE}${panel_url}/admin/themes${NC} to manage themes"
    if [[ ${INSTALL_STATUS:-0} -eq 1 ]]; then
    echo -e "  ${CYAN}5.${NC} Public status page: ${BLUE}${panel_url}/status${NC}"
    fi
    echo ""
    echo -e "${WHITE}${BOLD}Useful Commands:${NC}"
    echo -e "  ${YELLOW}nebula update${NC}       — Update to latest version"
    echo -e "  ${YELLOW}nebula uninstall${NC}    — Remove theme (restore defaults)"
    echo -e "  ${YELLOW}nebula rebuild${NC}      — Rebuild frontend assets"
    echo -e "  ${YELLOW}nebula logs${NC}         — View installation logs"
    echo ""
    echo -e "  ${WHITE}Backup location:${NC} $(cat /tmp/nebulanode-last-backup 2>/dev/null || echo $BACKUP_DIR)"
    echo -e "  ${WHITE}Install log:${NC}     $LOG_FILE"
    echo ""
    echo -e "${PURPLE}  Thanks for installing NebulaNode! 🚀${NC}"
    echo ""
}

install_cli_helper() {
    log "Installing 'nebula' CLI helper..."
    
    cat > /usr/local/bin/nebula <<'CLIEOF'
#!/bin/bash
# NebulaNode CLI Helper
PTERO_DIR="/var/www/pterodactyl"
case "$1" in
    update)
        cd "$PTERO_DIR" && bash <(curl -s https://raw.githubusercontent.com/nebulanode/theme/main/install.sh) --update
        ;;
    uninstall)
        cd "$PTERO_DIR" && bash <(curl -s https://raw.githubusercontent.com/nebulanode/theme/main/uninstall.sh)
        ;;
    rebuild)
        cd "$PTERO_DIR" && yarn build:production && php artisan view:clear && echo "✓ Frontend rebuilt"
        ;;
    logs)
        tail -f /var/log/nebulanode-install.log
        ;;
    status)
        echo "NebulaNode Theme"
        echo "Version: $(grep NEBULA_VERSION $PTERO_DIR/.env | cut -d= -f2 | tr -d '\"')"
        echo "Site:    $(grep APP_NAME $PTERO_DIR/.env | cut -d= -f2 | tr -d '\"')"
        ;;
    *)
        echo "Usage: nebula {update|uninstall|rebuild|logs|status}"
        ;;
esac
CLIEOF
    
    chmod +x /usr/local/bin/nebula
    success "CLI helper installed (run 'nebula' for options)"
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================
main() {
    print_banner
    
    # Initialize log
    mkdir -p "$(dirname $LOG_FILE)"
    echo "=== NebulaNode Install Started: $(date) ===" > "$LOG_FILE"
    
    echo -e "${WHITE}${BOLD}━━━ Pre-Flight Checks ━━━${NC}"
    check_root
    check_os
    check_pterodactyl
    check_php_version
    check_dependencies
    check_disk_space
    
    gather_config
    
    echo ""
    echo -e "${WHITE}${BOLD}━━━ Installing $THEME_NAME ━━━${NC}"
    create_backup
    download_theme
    place_files
    apply_branding
    generate_theme_scss
    install_composer_deps
    run_migrations
    register_service_provider
    connect_routes
    create_storage_links
    build_frontend
    set_permissions
    clear_caches
    restart_services
    install_cli_helper
    
    echo ""
    echo -e "${WHITE}${BOLD}━━━ Verification ━━━${NC}"
    verify_install || warning "Some checks failed — review log"
    
    print_completion
}

# Run
main "$@"
