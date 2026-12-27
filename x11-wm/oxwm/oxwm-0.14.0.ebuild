# Distributed under the terms of the GNU General Public License v2

EAPI=8

declare -g -r -A ZBS_DEPENDENCIES=(
	[N-V-__8AAKEzFAAA695b9LXBhUSVK5MAV_VKSm1mEj3Acbze.tar.gz]='https://www.lua.org/ftp/lua-5.4.8.tar.gz'
)
ZIG_SLOT="0.17"
inherit zig

DESCRIPTION="Dynamic window manager written in Zig with Lua configuration"
HOMEPAGE="https://github.com/tonybanters/oxwm"
SRC_URI="
	https://github.com/tonybanters/oxwm/archive/refs/tags/v${PV}.tar.gz -> ${P}.tar.gz
	${ZBS_DEPENDENCIES_SRC_URI}
"

LICENSE="GPL-3 MIT"
SLOT="0"
KEYWORDS="~amd64"

RDEPEND="
	dev-libs/libinput:=
	media-libs/fontconfig
	virtual/libudev:=
	x11-libs/libX11
	x11-libs/libXft
	x11-libs/libXinerama
"
DEPEND="${RDEPEND}"

src_install() {
	zig_src_install
	insinto /usr/share/xsessions
	doins resources/oxwm.desktop
	insinto /usr/share/oxwm
	doins templates/config.lua
	doman resources/oxwm.1
}
