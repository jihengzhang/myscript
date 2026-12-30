-----BEGIN PGP SIGNED MESSAGE-----
Hash: SHA512

Format: 3.0 (quilt)
Source: busybox
Binary: busybox, busybox-static, busybox-initramfs, busybox-udeb, busybox-syslogd, udhcpc, udhcpd
Architecture: any all
Version: 1:1.30.1-7ubuntu3.1
Maintainer: Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
Uploaders:  Chris Boot <bootc@debian.org>, Christoph Biedl <debian.axhn@manchmal.in-ulm.de>,
Homepage: http://www.busybox.net
Standards-Version: 4.1.5
Vcs-Browser: https://salsa.debian.org/installer-team/busybox
Vcs-Git: https://salsa.debian.org/installer-team/busybox.git
Build-Depends: debhelper (>= 11~), zip
Package-List:
 busybox deb utils optional arch=any
 busybox-initramfs deb shells optional arch=any
 busybox-static deb shells optional arch=any
 busybox-syslogd deb utils optional arch=all
 busybox-udeb udeb debian-installer optional arch=any
 udhcpc deb net optional arch=linux-any
 udhcpd deb net optional arch=linux-any
Checksums-Sha1:
 5d9a78fa2789cd22cdac78058296e195e67faf59 7793781 busybox_1.30.1.orig.tar.bz2
 a583fb5511b8a8d4d6592c20d23782e5edf19422 69584 busybox_1.30.1-7ubuntu3.1.debian.tar.xz
Checksums-Sha256:
 3d1d04a4dbd34048f4794815a5c48ebb9eb53c5277e09ffffc060323b95dfbdc 7793781 busybox_1.30.1.orig.tar.bz2
 5bc1660e21fb5a0b2ada3e26ae4e2d20d50477555e56df72503f0f091c4fd653 69584 busybox_1.30.1-7ubuntu3.1.debian.tar.xz
Files:
 4f72fc6abd736d5f4741fc4a2485547a 7793781 busybox_1.30.1.orig.tar.bz2
 04f6265701720f229db17025d1ed1e1e 69584 busybox_1.30.1-7ubuntu3.1.debian.tar.xz
Original-Maintainer: Debian Install System Team <debian-boot@lists.debian.org>

-----BEGIN PGP SIGNATURE-----

iQIzBAEBCgAdFiEER/Iq56J1QpFyK/CQ9uFA9ts1nlgFAma7e68ACgkQ9uFA9ts1
nlh2nxAAnLdbgKoBCmNn8hfk1ZdiY7f6PqjEUb1q1zb7dcboziEuVn7Ymqkfi1k+
h8Ikzm/sjkYn4aZ9IqeZr7JlpNmVZEjseDw4k11ouxFdopPDROU9wh5UqmvkDC2Y
bLQ46OHvbJ33l6xeyTRBFLqVbLkQUmyyvSNGNGEZpDFT/alciduD40aoVomTg4iC
ideHf8e4x1qklJHIXDquRUBBGxzCsswL7qG3cK6rDQSrJX7uAZSNrFMNphU+L+HP
ThpQLDancIJJ3yUPWNw+y6KyC7AjIweMNQH6ZkOegeoB2SsXu6tAgspLg9GYmzRU
HS0R129NPFyQ01qtfCk18j9e2sxe9RU+s7Bd61lbZSSkSzgt1AIi5Bna33W78QRb
KTlWSvM8RKCblbNzwZstnigUHuZHehukjkuHB3klZFlfysbuOC2Uqcp2h6LJQucv
Z1w0N/1K1clrCAwkf9GZycaKOpVZqD5DJr4tPkRlTuoalQMiEz3JWaMLIwHjEnE9
RHTomtamkjURJ3w0KWU76lHviGhduXECjJAX4rJuxU6tK6fwhX1VbmsAF5r3Fi7b
idGRWAw9TBsKFjmGSBdOgGLcvC11+UBWAVpD7FzRtw37wRAVlG2CH2qCRcl6qaST
vr29Qd/TtieEx9Rmd6GeRiV6RfdTikOWUv4bAqhofGkPZkXK14Q=
=+67N
-----END PGP SIGNATURE-----
