# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-dae-core-updater
PKG_VERSION:=1.2.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT

LUCI_TITLE:=LuCI support for updating DAE Universe / nikki-concord core binaries
LUCI_DESCRIPTION:=Download, verify and install honk-core, dae and concord binaries from upstream releases without rebuilding the firmware.
LUCI_PKGARCH:=all
LUCI_DEPENDS:=+luci-base +rpcd +curl +ca-bundle +jsonfilter +apk-openssl +libstdcpp +libgcc

define Package/luci-app-dae-core-updater/conffiles
/etc/config/dae_core_updater
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
