#!/usr/bin/env bash
set -euo pipefail

# Stage the separate SM7475/UKEE DT source into the kernel's Kbuild tree.
# The modules checkout is also linked at the sibling path expected by the
# Device Tree Makefile: $(srctree)/../sm8450-modules/...

KERNEL_DIR="${KERNEL_DIR:-kernel-source}"
DT_ROOT="${MARBLE_DT_SOURCE:-external/marble-devicetrees}"
MODULES_DIR="${KERNEL_DIR}/modules"

for required in \
  "${DT_ROOT}/Makefile" \
  "${DT_ROOT}/qcom/Makefile" \
  "${DT_ROOT}/qcom/ukee.dts" \
  "${DT_ROOT}/qcom/ukee.dtsi" \
  "${DT_ROOT}/qcom/marble-sm7475-pm8008-overlay.dts"; do
  if [[ ! -s "${required}" ]]; then
    echo "::error::Required Marble DT source file is missing: ${required}"
    exit 1
  fi
done

if [[ ! -d "${MODULES_DIR}/qcom/opensource" ]]; then
  echo "::error::The 6.6 vendor modules checkout is missing: ${MODULES_DIR}/qcom/opensource"
  exit 1
fi

kernel_abs="$(cd "${KERNEL_DIR}" && pwd -P)"
workspace_parent="$(dirname "${kernel_abs}")"
modules_abs="$(cd "${MODULES_DIR}" && pwd -P)"
modules_link="${workspace_parent}/sm8450-modules"

if [[ -L "${modules_link}" ]]; then
  current_target="$(readlink -f "${modules_link}")"
  if [[ "${current_target}" != "${modules_abs}" ]]; then
    echo "::error::Unexpected sm8450-modules symlink target: ${current_target}"
    exit 1
  fi
elif [[ -e "${modules_link}" ]]; then
  echo "::error::Refusing to overwrite existing ${modules_link}"
  exit 1
else
  ln -s "${modules_abs}" "${modules_link}"
fi

dts_root="${kernel_abs}/arch/arm64/boot/dts"
marble_dir="${dts_root}/marble-external"
qcom_dir="${marble_dir}/qcom"

# Do not assume arch/arm64/boot/dts/vendor is a directory. Some 6.6 kernel
# source trees already contain a non-directory object at that path. Stage the
# separate Marble DTS repository in its own Kbuild subtree instead of touching
# or replacing the kernel's existing vendor entry.
if [[ -e "${marble_dir}" && ! -d "${marble_dir}" ]]; then
  echo "::error::Cannot stage Marble DTS: ${marble_dir} exists and is not a directory"
  exit 1
fi
mkdir -p "${qcom_dir}"

# Register the isolated subtree after the kernel's existing conditional vendor
# logic. This preserves the stock Qualcomm and other upstream DTS directories.
dts_makefile="${dts_root}/Makefile"
if [[ ! -f "${dts_makefile}" ]]; then
  echo "::error::Kernel DTS Makefile is missing: ${dts_makefile}"
  exit 1
fi
if ! grep -Eq '^[[:space:]]*subdir-y[[:space:]]*\+=[[:space:]]*marble-external([[:space:]]|$)' "${dts_makefile}"; then
  printf '\n# Isolated external SM7475/Marble Device Tree subtree\nsubdir-y += marble-external\n' >> "${dts_makefile}"
fi

marble_makefile="${marble_dir}/Makefile"
cat > "${marble_makefile}" <<'EOF'
# SPDX-License-Identifier: GPL-2.0
subdir-y += qcom
EOF

# Copy only source assets from the external qcom tree. Its make rules are
# represented by a small profile-specific fragment to avoid unrelated targets.
while IFS= read -r -d '' source_file; do
  rel="${source_file#"${DT_ROOT}/qcom/"}"
  [[ "${rel}" == "Makefile" ]] && continue
  destination="${qcom_dir}/${rel}"
  mkdir -p "$(dirname "${destination}")"
  cp -f "${source_file}" "${destination}"
done < <(find "${DT_ROOT}/qcom" -type f -print0)

external_makefile="${qcom_dir}/marble-external-6.6.mk"
cat > "${external_makefile}" <<'EOF'
# Profile-specific SM7475/UKEE device-tree targets for Poco F5 (marble).
add-overlays = $(foreach o,$1,$(foreach b,$2,$(eval $(basename $b)-$(basename $o)-dtbs = $b $o) $(basename $b)-$(basename $o).dtb))
UKEE_BASE_DTB += ukee.dtb
UKEE_BOARDS += marble-sm7475-pm8008-overlay.dtbo
ukee-dtb-$(CONFIG_ARCH_CAPE) += $(call add-overlays, $(UKEE_BOARDS),$(UKEE_BASE_DTB))
dtb-y += $(ukee-dtb-y)
always-y += $(dtb-y)
EOF

qcom_makefile="${qcom_dir}/Makefile"
if [[ ! -f "${qcom_makefile}" ]]; then
  : > "${qcom_makefile}"
fi
include_line='include $(srctree)/arch/arm64/boot/dts/marble-external/qcom/marble-external-6.6.mk'
if ! grep -Fqx "${include_line}" "${qcom_makefile}"; then
  printf '\n# Marble SM7475/UKEE targets from the profile-specific DT repository\n%s\n' "${include_line}" >> "${qcom_makefile}"
fi

if ! grep -Fq 'UKEE_BASE_DTB += ukee.dtb' "${external_makefile}" || \
   ! grep -Fq 'marble-sm7475-pm8008-overlay.dtbo' "${external_makefile}" || \
   ! grep -Fq 'CONFIG_ARCH_CAPE' "${external_makefile}"; then
  echo "::error::External Kbuild fragment does not declare the Marble UKEE DT targets"
  exit 1
fi

printf 'Kernel DTS tree: %s\n' "${dts_root}"
printf 'Marble DT sources staged under: %s\n' "${qcom_dir}"
printf 'sm8450-modules link: %s -> %s\n' "${modules_link}" "${modules_abs}"
