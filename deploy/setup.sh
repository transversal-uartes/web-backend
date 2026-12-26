#!/usr/bin/env bash
# ==============================================================================
# Instalador y Configurador Interactivo - Backend Dpto. Transversal (Bun.js)
# ==============================================================================
# Uso: sudo bash deploy/setup.sh
#
# Qué hace este script:
#   1. Instala dependencias del sistema (curl, unzip, whiptail) y Bun.js si faltan.
#   2. Muestra una interfaz de terminal (TUI) para configurar usuario, servicio,
#      puerto, IP, IDs de Google Sheets y credenciales (pre-cargando valores si
#      ya existe un .env).
#   3. Genera/actualiza .env con permisos seguros (600) y ejecuta `bun install`.
#   4. Crea y habilita la unidad systemd (por defecto backend-bun.service).
#   5. Verifica estado del servicio y puerto en escucha.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$REPO_DIR/.env"
TUI_TITLE="Configurador Backend - Dpto. Transversal (Bun.js)"
USE_TUI=1

# ------------------------------------------------------------------------------
# Re-ejecutar con sudo si no somos root
# ------------------------------------------------------------------------------
if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    echo "Este script requiere permisos de administrador (sudo) para instalar paquetes y configurar systemd."
    exec sudo bash "$0" "$@"
fi

DEFAULT_USER="${SUDO_USER:-$(stat -c '%U' "$REPO_DIR" 2>/dev/null || echo mediacolab)}"
[[ "$DEFAULT_USER" == "root" ]] && DEFAULT_USER="mediacolab"

# ------------------------------------------------------------------------------
# Helpers de Interfaz (whiptail con respaldo CLI)
# ------------------------------------------------------------------------------
if [[ ! -t 0 || ! -t 1 ]]; then
    USE_TUI=0
fi

ensure_base_packages() {
    local missing=()
    for cmd_pkg in "curl:curl" "unzip:unzip" "whiptail:whiptail"; do
        local cmd="${cmd_pkg%%:*}"
        local pkg="${cmd_pkg##*:}"
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$pkg")
        fi
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "[*] Instalando paquetes base faltantes: ${missing[*]}..."
        apt-get update -qq
        apt-get install -y -qq "${missing[@]}"
    fi
    if ! command -v whiptail >/dev/null 2>&1; then
        USE_TUI=0
    fi
}

ui_msg() {
    local text="$1"
    if [[ "$USE_TUI" -eq 1 ]]; then
        whiptail --title "$TUI_TITLE" --msgbox "$text" 16 74
    else
        echo -e "\n============================================================\n$text\n============================================================\n"
    fi
}

ui_yesno() {
    local text="$1"
    local default_no="${2:-no}"
    if [[ "$USE_TUI" -eq 1 ]]; then
        if [[ "$default_no" == "yes" ]]; then
            whiptail --title "$TUI_TITLE" --defaultno --yesno "$text" 14 74
        else
            whiptail --title "$TUI_TITLE" --yesno "$text" 14 74
        fi
        return $?
    else
        local ans
        read -r -p "$text [s/N]: " ans
        [[ "$ans" =~ ^[sSyY]$ ]]
    fi
}

ui_input() {
    local prompt="$1"
    local default_val="${2:-}"
    local result=""
    if [[ "$USE_TUI" -eq 1 ]]; then
        result=$(whiptail --title "$TUI_TITLE" --inputbox "$prompt" 12 74 "$default_val" 3>&1 1>&2 2>&3) || {
            echo "Operación cancelada por el usuario." >&2
            exit 1
        }
    else
        read -r -p "$prompt [$default_val]: " result
        result="${result:-$default_val}"
    fi
    printf '%s' "$result"
}

ui_menu() {
    local prompt="$1"
    shift
    local result=""
    if [[ "$USE_TUI" -eq 1 ]]; then
        result=$(whiptail --title "$TUI_TITLE" --menu "$prompt" 16 74 6 "$@" 3>&1 1>&2 2>&3) || {
            echo "Operación cancelada por el usuario." >&2
            exit 1
        }
    else
        echo -e "\n$prompt" >&2
        local opts=("$@")
        local i=0
        while [[ $i -lt ${#opts[@]} ]]; do
            echo "  ${opts[$i]}) ${opts[$((i+1))]}" >&2
            i=$((i+2))
        done
        read -r -p "Elige una opción [${opts[0]}]: " result
        result="${result:-${opts[0]}}"
    fi
    printf '%s' "$result"
}

# Leer una variable existente desde .env (sin evaluar código)
read_env_var() {
    local file="$1"
    local key="$2"
    [[ -f "$file" ]] || return 0
    local line
    line=$(grep -E "^[[:space:]]*${key}=" "$file" | tail -n 1 || true)
    [[ -n "$line" ]] || return 0
    local val="${line#*=}"
    # Quitar comillas envolventes simples o dobles si existen
    if [[ "$val" =~ ^\"(.*)\"$ ]]; then
        val="${BASH_REMATCH[1]}"
    elif [[ "$val" =~ ^\'(.*)\'$ ]]; then
        val="${BASH_REMATCH[1]}"
    fi
    printf '%s' "$val"
}

# Encontrar o instalar Bun
find_bun() {
    local user="$1"
    local candidates=(
        "/usr/local/bin/bun"
        "$(command -v bun 2>/dev/null || true)"
        "/home/${user}/.bun/bin/bun"
        "/root/.bun/bin/bun"
    )
    for c in "${candidates[@]}"; do
        if [[ -n "$c" && -x "$c" ]]; then
            printf '%s' "$c"
            return 0
        fi
    done
    return 1
}

install_bun() {
    echo "[*] Instalando Bun.js..."
    export BUN_INSTALL="/usr/local"
    curl -fsSL https://bun.sh/install | bash
    if [[ ! -x /usr/local/bin/bun && -x /root/.bun/bin/bun ]]; then
        install -m 0755 /root/.bun/bin/bun /usr/local/bin/bun
    fi
    chmod 0755 /usr/local/bin/bun
}

# ------------------------------------------------------------------------------
# Inicio del flujo interactivo
# ------------------------------------------------------------------------------
ensure_base_packages

ui_msg "Bienvenido al instalador del Backend (Bun.js + Express).\n\nDirectorio detectado:\n  $REPO_DIR\n\nEste asistente configurará Bun.js, las variables de entorno (.env), las dependencias y el servicio systemd."

# 1. Usuario y nombre del servicio
SERVICE_USER=$(ui_input "Usuario de Linux que ejecutará el servicio backend:" "$DEFAULT_USER")
if ! id "$SERVICE_USER" >/dev/null 2>&1; then
    ui_msg "ERROR: El usuario '$SERVICE_USER' no existe en el sistema."
    exit 1
fi

SERVICE_NAME=$(ui_input "Nombre del servicio systemd (sin .service):" "backend-bun")
SERVICE_NAME="${SERVICE_NAME%.service}"
UNIT_PATH="/etc/systemd/system/${SERVICE_NAME}.service"

# 2. Verificar / instalar Bun.js
BUN_BIN="$(find_bun "$SERVICE_USER" || true)"
if [[ -z "$BUN_BIN" ]]; then
    if ui_yesno "No se encontró Bun.js instalado.\n\n¿Deseas instalar Bun.js ahora en /usr/local/bin/bun?"; then
        install_bun
        BUN_BIN="$(find_bun "$SERVICE_USER")"
    else
        ui_msg "Bun.js es obligatorio para ejecutar el backend. Abortando."
        exit 1
    fi
else
    # Asegurar symlink global en /usr/local/bin/bun si estaba solo en home
    if [[ "$BUN_BIN" != "/usr/local/bin/bun" && ! -x /usr/local/bin/bun ]]; then
        ln -sf "$BUN_BIN" /usr/local/bin/bun
        BUN_BIN="/usr/local/bin/bun"
    fi
fi

# 3. Cargar valores actuales de .env (si existe)
CUR_PORT="$(read_env_var "$ENV_FILE" "PORT")"
CUR_IP="$(read_env_var "$ENV_FILE" "IP")"
CUR_SPREADSHEET_ID="$(read_env_var "$ENV_FILE" "SPREADSHEET_ID")"
CUR_INV_ID="$(read_env_var "$ENV_FILE" "SPREADSHEET_INVENTARIO_ID")"
CUR_PLANT_ID="$(read_env_var "$ENV_FILE" "SPREADSHEET_PLANTILLAS_ID")"
CUR_GOOGLE_CREDS="$(read_env_var "$ENV_FILE" "GOOGLE_CREDENTIALS")"

# 4. Puerto e IP de escucha
PORT=$(ui_input "Puerto TCP donde escuchará el backend Express/Bun:" "${CUR_PORT:-8100}")
if [[ ! "$PORT" =~ ^[0-9]+$ ]] || (( PORT < 1 || PORT > 65535 )); then
    ui_msg "ERROR: Puerto inválido: '$PORT'."
    exit 1
fi

IP_CHOICE=$(ui_menu "Dirección IP de escucha del backend (actual: ${CUR_IP:-0.0.0.0}):" \
    "127.0.0.1" "Solo local (recomendado si FrankenPHP hace proxy de /api/*)" \
    "0.0.0.0"   "Todas las interfaces (accesible directo en la LAN en :$PORT)")
BIND_IP="$IP_CHOICE"

# 5. Variables de Google Sheets y Credenciales
EDIT_SECRETS="edit"
if [[ -f "$ENV_FILE" && -n "$CUR_SPREADSHEET_ID" ]]; then
    EDIT_SECRETS=$(ui_menu "Se detectó un archivo .env existente en $ENV_FILE." \
        "keep" "Mantener IDs de Spreadsheets y credenciales actuales (solo actualizar PORT/IP)" \
        "edit" "Revisar y editar IDs de Spreadsheets y credenciales")
fi

SPREADSHEET_ID="$CUR_SPREADSHEET_ID"
SPREADSHEET_INVENTARIO_ID="$CUR_INV_ID"
SPREADSHEET_PLANTILLAS_ID="$CUR_PLANT_ID"
GOOGLE_CREDENTIALS="$CUR_GOOGLE_CREDS"

if [[ "$EDIT_SECRETS" == "edit" ]]; then
    SPREADSHEET_ID=$(ui_input "SPREADSHEET_ID (Hoja principal de Kiosco/Registros - OBLIGATORIO):" "$CUR_SPREADSHEET_ID")
    if [[ -z "$SPREADSHEET_ID" ]]; then
        ui_msg "ERROR: SPREADSHEET_ID es obligatorio para que server.js inicie."
        exit 1
    fi

    SPREADSHEET_INVENTARIO_ID=$(ui_input "SPREADSHEET_INVENTARIO_ID (Hoja de Inventario/Préstamos - opcional):" "$CUR_INV_ID")
    SPREADSHEET_PLANTILLAS_ID=$(ui_input "SPREADSHEET_PLANTILLAS_ID (Hoja de Plantillas/Formatos - opcional):" "$CUR_PLANT_ID")

    CREDS_MODE=$(ui_menu "¿Cómo deseas proveer las credenciales de Google Service Account?" \
        "keep"  "Mantener método actual (${CUR_GOOGLE_CREDS:+GOOGLE_CREDENTIALS en .env}${CUR_GOOGLE_CREDS:-credentials.json local})" \
        "file"  "Importar JSON desde un archivo en disco hacia GOOGLE_CREDENTIALS en .env" \
        "local" "Usar archivo local ./credentials.json (sin GOOGLE_CREDENTIALS en .env)")

    if [[ "$CREDS_MODE" == "file" ]]; then
        JSON_SRC=$(ui_input "Ruta completa al archivo .json descargado de Google Cloud:" "$REPO_DIR/credentials.json")
        if [[ ! -f "$JSON_SRC" ]]; then
            ui_msg "ERROR: No se encontró el archivo '$JSON_SRC'."
            exit 1
        fi
        # Validar y compactar el JSON a una sola línea con Bun
        GOOGLE_CREDENTIALS=$("$BUN_BIN" -e '
            const fs = require("fs");
            const raw = fs.readFileSync(process.argv[1], "utf8");
            const obj = JSON.parse(raw);
            if (!obj.client_email || !obj.private_key) {
                console.error("El JSON no parece ser una cuenta de servicio válida.");
                process.exit(1);
            }
            process.stdout.write(JSON.stringify(obj));
        ' "$JSON_SRC")
    elif [[ "$CREDS_MODE" == "local" ]]; then
        GOOGLE_CREDENTIALS=""
        if [[ ! -f "$REPO_DIR/credentials.json" ]]; then
            ui_msg "AVISO: Recuerda colocar tu archivo 'credentials.json' en:\n  $REPO_DIR/credentials.json\ncon permisos chmod 600 antes de usar la API."
        fi
    fi
fi

# 6. Confirmación final
SUMMARY="Resumen de configuración a aplicar:\n\n"
SUMMARY+="  Repositorio:      $REPO_DIR\n"
SUMMARY+="  Binario Bun:      $BUN_BIN ($("$BUN_BIN" --version))\n"
SUMMARY+="  Usuario servicio: $SERVICE_USER\n"
SUMMARY+="  Unidad systemd:   $UNIT_PATH\n"
SUMMARY+="  Escucha en:       http://${BIND_IP}:${PORT}\n"
SUMMARY+="  Archivo .env:     $ENV_FILE (permisos 600)\n"
SUMMARY+="  SPREADSHEET_ID:   ${SPREADSHEET_ID:0:12}...\n"
if [[ -n "$GOOGLE_CREDENTIALS" ]]; then
    SUMMARY+="  Credenciales:     GOOGLE_CREDENTIALS en .env\n"
else
    SUMMARY+="  Credenciales:     $REPO_DIR/credentials.json\n"
fi
SUMMARY+="\n¿Deseas aplicar esta configuración ahora?"

if ! ui_yesno "$SUMMARY"; then
    echo "Instalación cancelada."
    exit 0
fi

# ------------------------------------------------------------------------------
# Aplicación de cambios
# ------------------------------------------------------------------------------
echo "[*] Escribiendo $ENV_FILE..."
if [[ -f "$ENV_FILE" ]]; then
    cp -a "$ENV_FILE" "${ENV_FILE}.bak.$(date +%Y%m%d_%H%M%S)"
fi

{
    echo "# Generado por deploy/setup.sh el $(date -Is)"
    echo "PORT=${PORT}"
    echo "IP=${BIND_IP}"
    echo "SPREADSHEET_ID=${SPREADSHEET_ID}"
    [[ -n "$SPREADSHEET_INVENTARIO_ID" ]] && echo "SPREADSHEET_INVENTARIO_ID=${SPREADSHEET_INVENTARIO_ID}"
    [[ -n "$SPREADSHEET_PLANTILLAS_ID" ]] && echo "SPREADSHEET_PLANTILLAS_ID=${SPREADSHEET_PLANTILLAS_ID}"
    [[ -n "$GOOGLE_CREDENTIALS" ]] && printf 'GOOGLE_CREDENTIALS=%s\n' "$GOOGLE_CREDENTIALS"
} > "$ENV_FILE"

chown "${SERVICE_USER}:${SERVICE_USER}" "$ENV_FILE"
chmod 600 "$ENV_FILE"

if [[ -f "$REPO_DIR/credentials.json" ]]; then
    chown "${SERVICE_USER}:${SERVICE_USER}" "$REPO_DIR/credentials.json"
    chmod 600 "$REPO_DIR/credentials.json"
fi

echo "[*] Instalando dependencias del proyecto con Bun..."
su -s /bin/bash "$SERVICE_USER" -c "cd '$REPO_DIR' && '$BUN_BIN' install"

echo "[*] Creando unidad systemd en $UNIT_PATH..."
cat <<EOF > "$UNIT_PATH"
[Unit]
Description=Backend de API en Bun.js - Dpto. Transversal UArtes
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
WorkingDirectory=${REPO_DIR}
ExecStart=${BUN_BIN} run server.js
Restart=always
RestartSec=3
Environment=NODE_ENV=production
Environment=TZ=America/Guayaquil
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
EOF

# Firewall UFW opcional si está activo y escucha en 0.0.0.0
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
    if [[ "$BIND_IP" == "0.0.0.0" ]]; then
        if ui_yesno "UFW está activo y el backend escucha en 0.0.0.0:${PORT}.\n\n¿Deseas abrir el puerto ${PORT}/tcp en UFW?" "yes"; then
            ufw allow "${PORT}/tcp" comment "Transversal Backend Bun"
        fi
    fi
fi

echo "[*] Recargando systemd y reiniciando ${SERVICE_NAME}.service..."
systemctl daemon-reload
systemctl enable "${SERVICE_NAME}.service"
systemctl restart "${SERVICE_NAME}.service"

sleep 2

STATUS_ACTIVE="$(systemctl is-active "${SERVICE_NAME}.service" || true)"
PORT_CHECK="$(ss -tlpn 2>/dev/null | grep -E ":${PORT}[[:space:]]" || true)"

if [[ "$STATUS_ACTIVE" == "active" && -n "$PORT_CHECK" ]]; then
    ui_msg "✅ Backend configurado y corriendo correctamente.\n\nServicio: ${SERVICE_NAME}.service (${STATUS_ACTIVE})\nPuerto:   ${BIND_IP}:${PORT}\n\nComandos útiles:\n  sudo systemctl status ${SERVICE_NAME}.service\n  journalctl -u ${SERVICE_NAME}.service -f"
else
    LOGS="$(journalctl -u "${SERVICE_NAME}.service" -n 15 --no-pager 2>/dev/null || true)"
    ui_msg "⚠️ El servicio no quedó escuchando en el puerto ${PORT} (estado: ${STATUS_ACTIVE}).\n\nÚltimos logs:\n${LOGS}"
    exit 1
fi
