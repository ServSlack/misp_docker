#!/bin/bash
# Updates the STIX submodules of the current checkout and installs cti-python-stix2 into the MISP venv.
# (Before: "git pull origin 2.5" - on a 3.0 checkout that would MERGE the 2.5 branch into the code. Removed.)
PATH_TO_MISP="${PATH_TO_MISP:-/var/www/MISP}"
cd "${PATH_TO_MISP}" || exit 1
git submodule update --init --recursive
cd "${PATH_TO_MISP}/app/files/scripts/cti-python-stix2" || exit 1
chown -R www-data:www-data "${PATH_TO_MISP}/"
sudo -H -u www-data "${PATH_TO_MISP}/venv/bin/pip" install .
chmod -R 750 "${PATH_TO_MISP}/app/Config/"
