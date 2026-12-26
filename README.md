# Web Backend — Dpto. Transversal (UArtes)

API REST en **Express 5** ejecutada con **Bun.js** (`/usr/local/bin/bun`, v1.4+), conectada a **Google Sheets API v4** mediante cuenta de servicio para dar soporte a los módulos del Departamento Transversal de la Universidad de las Artes.

## Requisitos

- **Bun.js** instalado (`bun --version`).
- Cuenta de servicio de Google Cloud con permisos de **Editor** sobre los Google Spreadsheets del departamento.

## Instalación y configuración

1. Instala las dependencias:
   ```bash
   bun install
   ```
2. Crea el archivo `.env` a partir de la plantilla [`.env.example`](.env.example):
   ```bash
   cp .env.example .env
   ```
3. Configura en `.env`:
   - `SPREADSHEET_ID`: ID del spreadsheet principal de registros/kiosco.
   - `SPREADSHEET_INVENTARIO_ID`: ID del spreadsheet de inventario y préstamos.
   - `SPREADSHEET_PLANTILLAS_ID`: ID del spreadsheet de plantillas y formatos de actas.
   - `GOOGLE_CREDENTIALS`: JSON completo de la cuenta de servicio en una sola línea *(alternativamente, puedes omitir esta variable y guardar `credentials.json` en la raíz del proyecto; está ignorado por Git)*.
   - `PORT` (opcional, por defecto `8100`) e `IP` (opcional, por defecto `0.0.0.0`).

> Bun carga automáticamente el archivo `.env` del directorio de trabajo sin necesidad de `dotenv`.

## Ejecución local

- **Desarrollo (auto-recarga):**
  ```bash
  bun run dev
  ```
- **Producción:**
  ```bash
  bun run start
  ```

## Despliegue en Ubuntu Server (`dttcpe-server`) con `systemd`

### Opción rápida (script interactivo recomendado)

Ejecuta el asistente de terminal incluido, que instala Bun.js si falta, configura `.env`, instala dependencias y crea/reinicia `backend-bun.service`:

```bash
sudo bash deploy/setup.sh
```

### Opción manual

1. Clona el repositorio en `/opt/servidor/backend`, ejecuta `bun install` y crea `/opt/servidor/backend/.env`.
2. Copia la plantilla [`deploy/backend-bun.service.example`](deploy/backend-bun.service.example):
   ```bash
   sudo cp /opt/servidor/backend/deploy/backend-bun.service.example /etc/systemd/system/backend-bun.service
   ```
3. Habilita e inicia el servicio:
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl enable --now backend-bun.service
   sudo systemctl status backend-bun.service
   ```
4. Ver logs en vivo:
   ```bash
   journalctl -u backend-bun.service -f
   ```

## Endpoints

- `POST /api/kiosk`: validación de técnicos, verificación/registro de usuarios, entradas, salidas normales y retroactivas, eventos y control de préstamos físicos del kiosco.
- *(El `Caddyfile` del frontend en FrankenPHP enruta `/api/*` desde `:8000` hacia `127.0.0.1:8100`).*

---

## Despliegue alternativo en Vercel (Opcional)

Este repositorio incluye [`vercel.json`](vercel.json) (runtime **Bun 1.x** + **Fluid Compute**) y exporta la instancia de Express (`module.exports = app`) en `server.js`, de modo que funciona tanto en `dttcpe-server` como en Vercel sin cambios de código.

### Pasos para desplegar en Vercel

1. **Importar el repositorio:**
   - Desde el dashboard de [Vercel](https://vercel.com) → **Add New → Project** → importa `transversal-uartes/web-backend`, o desde CLI:
     ```bash
     npm i -g vercel
     vercel link
     ```
2. **Configurar las Variables de Entorno** (*Project Settings → Environment Variables* o `vercel env add`):
   - `SPREADSHEET_ID` *(obligatoria)*
   - `SPREADSHEET_INVENTARIO_ID`
   - `SPREADSHEET_PLANTILLAS_ID`
   - `GOOGLE_CREDENTIALS` *(JSON completo de la cuenta de servicio en una sola línea; en Vercel **no** se usa `credentials.json` local)*
3. **Desplegar:**
   - Con Git conectado, cada `git push` a `main` despliega automáticamente; o manualmente con:
     ```bash
     vercel --prod
     ```
4. **Conectar con el Frontend:**
   - Copia la URL pública asignada al backend (ej. `https://transversal-backend.vercel.app`) y úsala como `BACKEND_URL` en las variables de entorno del proyecto **frontend** en Vercel.

> **Nota:** Si deseas asegurar que Vercel use el instalador de Bun durante el build, genera y versiona `bun.lock` ejecutando `bun install`. En Vercel no es necesario definir `PORT` ni `IP`.
