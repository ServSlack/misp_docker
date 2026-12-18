#!/bin/bash
#
# Atualiza uma instância EXISTENTE (containers misp_web + misp_db criados por este projeto) do MISP 2.5 para o 3.0.
# Segue o docs/UPGRADE.md do MISP 3.0: atualizar o código e depois "cake Admin runUpgrade" (offline, via CLI).
#
# Uso:   ./4-Upgrade_MISP_2.5_to_3.0.sh [versão]      (padrão: 3.0  | ex.: v3.0.1)
# Rode dentro de tmux/screen: em instâncias grandes o runUpgrade leva HORAS e
# uma sessão SSH que cai interrompe o processo no meio.
#
# O que o script faz:
#   1. verifica containers, versão atual e MariaDB (>= 10.11)
#   2. faz backup do banco (mariadb-dump) e de app/Config + .gnupg em BACKUP_DIR
#   3. mostra a estimativa de espaço em disco da conversão (~3,5x a tabela attributes)
#   4. atualiza o código dentro do misp_web (git checkout, submódulos, composer, pip, misp-modules)
#   5. instala o novo worker (scheduler) e a correção do misp-modules no supervisor
#   6. roda "cake Admin runUpgrade" e reinicia apache/workers
#
set -euo pipefail

TARGET="${1:-3.0}"
WEB=misp_web
DB=misp_db
MISP=/var/www/MISP
CAKE="${MISP}/app/Console/cake"
BACKUP_DIR="${BACKUP_DIR:-/srv/MISP/backup-pre-3.0-$(date +%Y%m%d-%H%M%S)}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

BLUE="\033[1;34m"; GREEN="\033[1;32m"; RED="\033[1;31m"; YELLOW="\033[1;33m"; NC="\033[0m"
step() { echo -e "${BLUE}[ETAPA]${NC} $1"; }
ok()   { echo -e "${GREEN}[OK]${NC} $1"; }
warn() { echo -e "${YELLOW}[AVISO]${NC} $1"; }
die()  { echo -e "${RED}[ERRO]${NC} $1"; exit 1; }
www()  { docker exec -u www-data -w "${MISP}" "${WEB}" "$@"; }
dbq()  { docker exec "${DB}" sh -c "mariadb -uroot -p\"\$MYSQL_ROOT_PASSWORD\" -N -e \"$1\""; }

# ---------------------------------------------------------------- 1. verificações
step "Verificando containers"
for c in "${WEB}" "${DB}"; do
    [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" = "true" ] || die "Container $c não está em execução."
done

CURRENT=$(docker exec "${WEB}" cat "${MISP}/VERSION.json" | tr -d ' \n')
echo "    Versão atual: ${CURRENT}"
grep -q '"major":2,' <<< "${CURRENT}" || die "Esta instância não está no MISP 2.x (${CURRENT}). Nada a fazer."
grep -q '"minor":5,' <<< "${CURRENT}" || die "Atualize primeiro para a 2.5 (o caminho para a 3.0 parte da 2.5)."

MARIADB_VER=$(dbq "SELECT VERSION();" | cut -d- -f1)
echo "    MariaDB: ${MARIADB_VER}"
if [ "$(printf '%s\n%s\n' "10.11" "${MARIADB_VER}" | sort -V | head -n1)" != "10.11" ]; then
    die "O MISP 3.0 exige MariaDB >= 10.11 (atual: ${MARIADB_VER}). Atualize a imagem do misp_db antes."
fi
ok "Pré-requisitos atendidos"

# ---------------------------------------------------------------- 2. backup
step "Fazendo backup em ${BACKUP_DIR}"
mkdir -p "${BACKUP_DIR}"
chmod 700 "${BACKUP_DIR}"
DBNAME=$(docker exec "${DB}" sh -c 'echo "${MYSQL_DATABASE:-misp}"')
docker exec "${DB}" sh -c "mariadb-dump -uroot -p\"\$MYSQL_ROOT_PASSWORD\" --single-transaction --routines --triggers --hex-blob ${DBNAME}" \
    | gzip > "${BACKUP_DIR}/${DBNAME}.sql.gz"
[ -s "${BACKUP_DIR}/${DBNAME}.sql.gz" ] || die "O backup do banco ficou vazio."
docker exec "${WEB}" tar czf - -C "${MISP}" app/Config .gnupg > "${BACKUP_DIR}/misp_config_gnupg.tgz"
docker exec "${WEB}" git -C "${MISP}" rev-parse HEAD > "${BACKUP_DIR}/misp_commit_2.5.txt"
ok "Backup concluído: $(du -sh "${BACKUP_DIR}" | cut -f1) (os anexos em app/files NÃO estão neste backup)"

# ---------------------------------------------------------------- 3. espaço em disco
step "Estimando espaço em disco para a conversão"
ATTR_BYTES=$(dbq "SELECT COALESCE(SUM(data_length+index_length),0) FROM information_schema.tables WHERE table_schema='${DBNAME}' AND table_name='attributes';")
ATTR_ROWS=$(dbq "SELECT COUNT(*) FROM ${DBNAME}.attributes;")
NEED_GB=$(awk -v b="${ATTR_BYTES}" 'BEGIN{printf "%.1f", b*3.5/1024/1024/1024}')
echo "    attributes: ${ATTR_ROWS} linhas, $(awk -v b="${ATTR_BYTES}" 'BEGIN{printf "%.1f", b/1024/1024/1024}') GB"
echo "    Espaço livre recomendado (datadir + tmpdir): ~${NEED_GB} GB"
docker exec "${DB}" df -h /var/lib/mysql /tmp | sed 's/^/    /'
warn "O runUpgrade deixa o MISP offline. Estimativa: ~8.000 atributos/s no backfill, mais a reconstrução da tabela attributes."
read -r -p "Digite SIM para continuar com o upgrade para ${TARGET}: " CONFIRM
[ "${CONFIRM}" = "SIM" ] || die "Cancelado pelo usuário."

# ---------------------------------------------------------------- 4. código
step "Atualizando o código do MISP para ${TARGET}"
www git config core.filemode false
# O INSTALL.sh alterou composer.json/lock (composer require dos extras); restaura para o checkout ficar limpo
www git checkout -- app/composer.json 2>/dev/null || true
DIRTY=$(www git status --porcelain --untracked-files=no)
[ -z "${DIRTY}" ] || die "Há alterações locais no código do MISP; resolva antes de continuar:\n${DIRTY}"

if [[ "${TARGET}" == v* ]]; then
    www git fetch origin tag "${TARGET}" --no-tags
    www git checkout -q "${TARGET}"
else
    www git fetch origin "${TARGET}"
    www git checkout -q -B "${TARGET}" "origin/${TARGET}"
fi
www git submodule sync --recursive
www git submodule update --init --recursive
www git submodule foreach --recursive git config core.filemode false > /dev/null
ok "Código em $(docker exec "${WEB}" cat ${MISP}/VERSION.json | tr -d ' \n')"

step "Dependências do Composer (PHP >= 8.3)"
docker exec -u www-data -w "${MISP}/app" -e HOME=/var/www "${WEB}" composer install --no-dev --no-interaction --prefer-dist
docker exec -u www-data -w "${MISP}/app" -e HOME=/var/www "${WEB}" composer require --no-interaction --with-all-dependencies \
    elasticsearch/elasticsearch aws/aws-sdk-php jakub-onderka/openid-connect-php || warn "Extras opcionais do composer não instalados."

step "Dependências Python (venv) e misp-modules"
www "${MISP}/venv/bin/pip" install -q -r "${MISP}/requirements.txt"
www "${MISP}/venv/bin/pip" install -q "${MISP}/app/files/scripts/cti-python-stix2" || warn "cti-python-stix2 não reinstalado."
docker exec "${WEB}" bash -c '
    set -e
    if [ -d /usr/local/src/misp-modules/.git ]; then
        git -C /usr/local/src/misp-modules fetch -q origin && git -C /usr/local/src/misp-modules checkout -q origin/main
    else
        git clone -q https://github.com/MISP/misp-modules.git /usr/local/src/misp-modules
    fi
    chown -R www-data:www-data /usr/local/src/misp-modules
    sudo -u www-data -H /var/www/MISP/venv/bin/pip install -q "/usr/local/src/misp-modules[all]"
' || warn "misp-modules não foi atualizado - verifique manualmente."
docker exec -u root "${WEB}" chown -R www-data:www-data "${MISP}"

# ---------------------------------------------------------------- 5. supervisor
step "Atualizando o supervisor (worker scheduler + misp-modules sem -s)"
docker cp "${SCRIPT_DIR}/web/files/misp-workers.conf" "${WEB}:/etc/supervisor/conf.d/misp-workers.conf"
docker cp "${SCRIPT_DIR}/web/files/supervisord.conf" "${WEB}:/etc/supervisor/conf.d/supervisord.conf"
docker exec "${WEB}" supervisorctl reread
docker exec "${WEB}" supervisorctl update
ok "Supervisor atualizado"

# ---------------------------------------------------------------- 6. runUpgrade
step "Executando 'cake Admin runUpgrade' (offline, pode levar horas - não interrompa)"
docker exec -it -u www-data -w "${MISP}/app" "${WEB}" "${CAKE}" Admin runUpgrade \
    || die "O runUpgrade parou. Corrija o que ele indicar e rode de novo: docker exec -it -u www-data ${WEB} ${CAKE} Admin runUpgrade (ele continua de onde parou)."

step "Reiniciando Apache (limpa o cache do PHP com o schema antigo), workers e misp-modules"
docker exec "${WEB}" supervisorctl restart apache2 'misp-workers:*' misp-modules || docker restart "${WEB}"

step "Diagnóstico do schema"
www "${CAKE}" Admin schemaDiagnostics || true

ok "Upgrade para ${TARGET} concluído. Backup em ${BACKUP_DIR}"
cat <<EOF

Próximos passos (docs/UPGRADE.md do MISP 3.0):
  - As correlações são recriadas em background (horas em instâncias grandes).
  - Quando a recorrelação terminar:
      docker exec -u www-data ${WEB} ${CAKE} Event generateTopCorrelations
      e, na página "Over-correlating values", clique no botão para recalcular.
  - O histórico de logs (logs/audit_logs) é recopiado em background, do mais novo para o mais antigo:
      docker exec -u www-data ${WEB} ${CAKE} LogTables status
  - Monitoramento: pare de alertar por db_version (fixo em 159) e alerte por migrations_pending > 0 / migrations_failed > 0.
  - Opcional: apague as chaves Redis misp:cidr_cache_list e misp:correlation_exclusions.
EOF
