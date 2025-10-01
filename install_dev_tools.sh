#!/usr/bin/env bash
# install_dev_tools.sh
# Idempotent setup for DevOps & ML environment on Debian/Ubuntu
set -euo pipefail

LOGFILE="$(pwd)/install.log"
touch "$LOGFILE"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOGFILE"; }
hr() { log "------------------------------------------------------------"; }

# ---- Helpers ----
have() { command -v "$1" >/dev/null 2>&1; }

ver_ge() { # usage: ver_ge "3.10.2" "3.9"
  [ "$(printf '%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

require_sudo() {
  if [ "$EUID" -ne 0 ]; then
    log "Скрипт бажано запускати з sudo (деякі кроки потребують root).";
  fi
}

detect_os() {
  if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS_ID="${ID:-}"
    OS_LIKE="${ID_LIKE:-}"
  else
    OS_ID=""
    OS_LIKE=""
  fi
}
apt_update_once() {
  if [ ! -f /var/lib/apt/periodic/update-success-stamp ] || \
     [ $(( $(date +%s) - $(stat -c %Y /var/lib/apt/periodic/update-success-stamp 2>/dev/null || echo 0) )) -gt 600 ]; then
    log "apt-get update..."
    apt-get update -y | tee -a "$LOGFILE"
    mkdir -p /var/lib/apt/periodic && date +%s > /var/lib/apt/periodic/update-success-stamp || true
  else
    log "apt кеш свіжий — пропускаю apt-get update."
  fi
}

# ---- Docker & Compose ----
install_docker() {
  if have docker; then
    log "Docker вже встановлено: $(docker --version 2>/dev/null || true)"
  else
    log "Встановлюю Docker (репозиторій Docker)..."
    apt_update_once
    apt-get install -y ca-certificates curl gnupg lsb-release | tee -a "$LOGFILE"

    install -m 0755 -d /etc/apt/keyrings
    if [ ! -f /etc/apt/keyrings/docker.gpg ]; then
      curl -fsSL https://download.docker.com/linux/$(. /etc/os-release; echo "$ID")/gpg | \
        gpg --dearmor -o /etc/apt/keyrings/docker.gpg
      chmod a+r /etc/apt/keyrings/docker.gpg
    fi

    DOCKER_REPO_LINE="deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/$(. /etc/os-release; echo "$ID") $(. /etc/os-release; echo "$VERSION_CODENAME") stable"
    if ! grep -qF "$DOCKER_REPO_LINE" /etc/apt/sources.list.d/docker.list 2>/dev/null; then
      echo "$DOCKER_REPO_LINE" > /etc/apt/sources.list.d/docker.list
    fi

    apt_update_once
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin | tee -a "$LOGFILE"

    systemctl enable --now docker || true
    log "Docker встановлено: $(docker --version 2>/dev/null || echo 'ok')"

    # додати поточного користувача до групи docker (без зупинки скрипта)
    if getent group docker >/dev/null 2>&1; then
      usermod -aG docker "${SUDO_USER:-$USER}" || true
      log "Користувача ${SUDO_USER:-$USER} додано до групи 'docker' (потрібне повторне логінування для ефекту)."
    fi
  fi

  # Compose v2 як плагін: команда "docker compose"
  if docker compose version >/dev/null 2>&1; then
    log "Docker Compose доступний як 'docker compose': $(docker compose version | head -n1)"
  elif have docker-compose; then
    log "Знайдено legacy 'docker-compose': $(docker-compose -v)"
  else
    log "Docker Compose не знайдено, спробую встановити плагін ще раз."
    apt_update_once
    apt-get install -y docker-compose-plugin | tee -a "$LOGFILE" || true

    if docker compose version >/dev/null 2>&1; then
      log "Docker Compose встановлено як плагін."
    else
      log "⚠️ Не вдалося встановити плагін docker compose. Можливо, стара ОС. Рекомендація: оновити дистрибутив або встановити standalone binary Compose v2."
    fi
  fi
}

# ---- Python & pip (apt або pyenv) ----
ensure_python39_plus() {
  local PYBIN=""
  if have python3; then PYBIN="python3"; elif have python; then PYBIN="python"; else PYBIN=""; fi

  local PYVER="0"
  if [ -n "$PYBIN" ]; then PYVER="$($PYBIN -c 'import sys; print(".".join(map(str, sys.version_info[:3])))' 2>/dev/null || echo 0)"; fi

  if [ -n "$PYBIN" ] && ver_ge "$PYVER" "3.9"; then
    log "Python уже є (>=3.9): $PYBIN $PYVER"
    return
  fi

  detect_os
  if [[ "$OS_ID" =~ (ubuntu|debian) || "$OS_LIKE" =~ (debian|ubuntu) ]]; then
    log "Спроба встановити Python 3.10 через apt..."
    apt_update_once
    # пробуємо популярні пакети; не всі дистрибутиви мають 3.10 з коробки
    apt-get install -y python3 python3-venv python3-pip | tee -a "$LOGFILE"

    PYBIN="$(command -v python3 || true)"
    PYVER="$($PYBIN -c 'import sys; print(".".join(map(str, sys.version_info[:3])))' 2>/dev/null || echo 0)"

    if [ -n "$PYBIN" ] && ver_ge "$PYVER" "3.9"; then
      log "Python встановлено через apt: $PYBIN $PYVER"
      return
    else
      log "apt не дає Python>=3.9. Перехід на встановлення через pyenv..."
    fi
  else
    log "Непідтримуваний/невідомий дистрибутив — використаю pyenv."
  fi

  # Встановлення через pyenv (користувацьке)
  if [ ! -d "/usr/local/pyenv" ]; then
    log "Ставлю залежності для збірки Python..."
    apt_update_once
    apt-get install -y make build-essential libssl-dev zlib1g-dev \
      libbz2-dev libreadline-dev libsqlite3-dev wget curl llvm \
      libncursesw5-dev xz-utils tk-dev libxml2-dev libxmlsec1-dev \
      libffi-dev liblzma-dev | tee -a "$LOGFILE"

    log "Ставлю pyenv у /usr/local/pyenv ..."
    git clone https://github.com/pyenv/pyenv.git /usr/local/pyenv | tee -a "$LOGFILE"
  else
    log "pyenv вже є у /usr/local/pyenv"
  fi

  export PYENV_ROOT="/usr/local/pyenv"
  export PATH="$PYENV_ROOT/bin:$PATH"
  if ! have pyenv; then
    log "Не знаходжу pyenv у PATH, додаю тимчасово для цього сеансу."
  fi

  # Вибір версії Python для інсталяції через pyenv
  PYENV_PY="3.10.14"
  if ! pyenv versions --bare 2>/dev/null | grep -qx "$PYENV_PY"; then
    log "pyenv: встановлюю Python $PYENV_PY (це може зайняти час)..."
    pyenv install -s "$PYENV_PY" | tee -a "$LOGFILE"
  fi
  pyenv global "$PYENV_PY"
  hash -r
  PYBIN="$(pyenv which python)"
  PYVER="$($PYBIN -c 'import sys; print(".".join(map(str, sys.version_info[:3])))')"
  log "Python через pyenv: $PYBIN $PYVER"

  # Додаємо у shell rc для майбутніх сесій
  for RC in "/etc/profile.d/pyenv.sh" "/home/${SUDO_USER:-$USER}/.bashrc"; do
    if [ ! -f "$RC" ] || ! grep -q "pyenv init" "$RC" 2>/dev/null; then
      log "Додаю ініціалізацію pyenv у $RC"
      {
        echo 'export PYENV_ROOT="/usr/local/pyenv"'
        echo 'export PATH="$PYENV_ROOT/bin:$PATH"'
        echo 'eval "$(pyenv init -)"'
      } | tee -a "$RC" >/dev/null
    fi
  done
}

ensure_pip() {
  local PYBIN="$(command -v python3 || command -v python || true)"
  if [ -z "$PYBIN" ]; then
    log "❌ Не знайдено Python для встановлення pip."
    return 1
  fi
  if "$PYBIN" -m pip --version >/dev/null 2>&1; then
    log "pip вже є: $("$PYBIN" -m pip --version)"
  else
    log "Встановлюю pip..."
    if have apt-get; then
      apt_update_once
      apt-get install -y python3-pip | tee -a "$LOGFILE" || true
    fi
    if ! "$PYBIN" -m pip --version >/dev/null 2>&1; then
      curl -fsSL https://bootstrap.pypa.io/get-pip.py -o /tmp/get-pip.py
      "$PYBIN" /tmp/get-pip.py | tee -a "$LOGFILE"
    fi
    log "pip встановлено: $("$PYBIN" -m pip --version)"
  fi
}

# ---- Python пакети ----
ensure_python_packages() {
  local PYBIN="$(command -v python3 || command -v python)"
  local PIPBIN="$PYBIN -m pip"

  # оновимо pip/Setuptools/ wheel
  $PIPBIN install --upgrade --user pip setuptools wheel | tee -a "$LOGFILE"

  # Django, torch, torchvision, pillow — інсталяція/оновлення
  local pkgs=(django torch torchvision pillow)
  for p in "${pkgs[@]}"; do
    if "$PYBIN" -c "import importlib; import sys; sys.exit(0 if importlib.util.find_spec('$p') else 1)" 2>/dev/null; then
      log "Python пакет '$p' вже встановлено — оновлю не примусово (idempotent)."
      $PIPBIN install --upgrade --user "$p" | tee -a "$LOGFILE" || true
    else
      log "Встановлюю пакет '$p'..."
      $PIPBIN install --user "$p" | tee -a "$LOGFILE"
    fi
  done
}

# ---- Version report ----
report_versions() {
  hr
  log "ПІДСУМОК ВЕРСІЙ:"
  if have docker; then log "Docker: $(docker --version)"; else log "Docker: НЕ встановлено"; fi
  if docker compose version >/dev/null 2>&1; then
    log "Docker Compose: $(docker compose version | head -n1)"
  elif have docker-compose; then
    log "Docker Compose (legacy): $(docker-compose -v)"
  else
    log "Docker Compose: НЕ встановлено"
  fi

  local PYBIN="$(command -v python3 || command -v python || true)"
  if [ -n "${PYBIN:-}" ]; then
    log "Python: $("$PYBIN" -c 'import sys; print(".".join(map(str, sys.version_info[:3])))')  ($PYBIN)"
    if "$PYBIN" -m pip --version >/dev/null 2>&1; then
      log "pip: $("$PYBIN" -m pip --version)"
    else
      log "pip: НЕ встановлено"
    fi
    # модулі + версії
    for m in django torch torchvision PIL; do
      if "$PYBIN" - <<'PY' 2>/dev/null; then
import importlib, pkgutil, sys
mods = ["django","torch","torchvision","PIL"]
for name in mods:
    spec = pkgutil.find_loader(name)
    if not spec:
        print(f"{name}: NOT INSTALLED")
    else:
        try:
            mod = importlib.import_module(name)
            ver = getattr(mod, "__version__", getattr(getattr(mod,"__about__",object()),"__version__", "unknown"))
        except Exception:
            ver = "unknown"
        print(f"{name}: {ver}")
PY
      # then :; else
        log "Не вдалося прочитати версії модулів."
      fi
    done
  else
    log "Python: НЕ встановлено"
  fi
  hr
  log "Лог інсталяції: $LOGFILE"
}

# ---- Main flow ----
main() {
  require_sudo
  detect_os
  log "Початок встановлення. ОС: ID=${OS_ID:-?} ID_LIKE=${OS_LIKE:-?}"
  hr

  if [[ "$OS_ID" =~ (ubuntu|debian) || "$OS_LIKE" =~ (debian|ubuntu) ]]; then
    install_docker
    ensure_python39_plus
    ensure_pip
    ensure_python_packages
  else
    log "⚠️ Дистрибутив не розпізнано як Debian/Ubuntu. Скрипт намагатиметься поставити Python через pyenv та пропустить встановлення Docker через apt."
    ensure_python39_plus
    ensure_pip
    ensure_python_packages
  fi

  report_versions
  log "Готово ✅"
}

main "$@"
