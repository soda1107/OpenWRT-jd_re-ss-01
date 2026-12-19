# SPDX-License-Identifier: MIT

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-dae-core-updater
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT

LUCI_TITLE:=LuCI support for updating DAE Universe core binaries
LUCI_DESCRIPTION:=Download, verify and install honk-core and dae binaries from upstream releases without rebuilding the firmware.
LUCI_PKGARCH:=all
LUCI_DEPENDS:=+luci-base +rpcd +curl +ca-bundle +jsonfilter +apk-openssl

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
