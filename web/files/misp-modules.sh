#!/bin/bash
# misp-modules 3.x for MISP 3.0
# Instalado no venv do MISP (/var/www/MISP/venv) pelo método oficial: pip install .[all]
# (o antigo "poetry install --with unstable" não funciona mais: esse grupo foi removido do projeto)

MISP_MODULES_VERSION="${MISP_MODULES_VERSION:-main}"
MISP_VENV=/var/www/MISP/venv

# Dependências de sistema dos módulos ([all] precisa de libpoppler-cpp-dev, libzbar0 e tesseract-ocr)
sudo apt install -y git libpq5 libjpeg-dev tesseract-ocr libpoppler-cpp-dev imagemagick virtualenv libopencv-dev \
    zbar-tools libzbar0 libzbar-dev libfuzzy-dev libcaca-dev python3.12-venv

# Clonar o repositório misp-modules na versão escolhida
sudo git clone --branch "${MISP_MODULES_VERSION}" https://github.com/MISP/misp-modules.git /usr/local/src/misp-modules
cd /usr/local/src/misp-modules || exit 1
sudo git submodule update --init

# Reaproveita o venv do MISP (criado pelo INSTALL.sh); só cria se não existir
if [ ! -x "${MISP_VENV}/bin/python" ]; then
    sudo -u www-data python3 -m venv "${MISP_VENV}"
fi
sudo chown -R www-data:www-data "${MISP_VENV}"
sudo chown -R www-data:www-data /usr/local/src/misp-modules

# Instala todos os módulos + extras que já eram usados
sudo -u www-data -H "${MISP_VENV}/bin/pip" install --upgrade pip
sudo -u www-data -H "${MISP_VENV}/bin/pip" install "/usr/local/src/misp-modules[all]"
sudo -u www-data -H "${MISP_VENV}/bin/pip" install pyonyphe ODTReader

# Corrigir uso de função descontinuada do pytz (só se o arquivo existir nesta versão)
PYTZ_TZINFO=$(ls ${MISP_VENV}/lib/python3*/site-packages/pytz/tzinfo.py 2>/dev/null | head -n 1)
if [ -n "${PYTZ_TZINFO}" ]; then
    sudo sed -i 's/datetime.utcfromtimestamp(0)/datetime.fromtimestamp(0, datetime.UTC)/' "${PYTZ_TZINFO}"
fi

"${MISP_VENV}/bin/misp-modules" --version && echo "Instalação dos MISP Modules concluída."
