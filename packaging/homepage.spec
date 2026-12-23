%global debug_package %{nil}
%global __os_install_post %{nil}
Name:           homepage
Version:        %{homepage_version}
Release:        %{homepage_release}
Summary:        Self-hosted services dashboard
License:        GPL-3.0-only
URL:            https://gethomepage.dev/
Source0:        homepage-payload.tar.gz
Source1:        homepage.service
Source2:        homepage.sysconfig
Source3:        LICENSE
ExclusiveArch:  x86_64 aarch64
# The standalone bundle includes private modules. Do not advertise them as system libraries.
AutoReqProv:    no
Requires:       nodejs24, /usr/bin/node-24, iputils, ca-certificates
Requires:       glibc, libgcc, libstdc++, systemd
Requires(pre):  shadow-utils
Requires(post): systemd
Requires(preun): systemd
Requires(postun): systemd

%description
Homepage provides a configurable dashboard for self-hosted services.
This package runs the standalone application under systemd using Node.js 24.

%prep
%setup -q -c

%build

%install
app=%{buildroot}/usr/lib/homepage
install -d "$app" %{buildroot}/etc/homepage
cp -a . "$app/"
rm -rf "$app/.next/cache"
ln -s /var/cache/homepage "$app/.next/cache"
install -m 0640 "$app"/src/skeleton/* %{buildroot}/etc/homepage/
install -D -m 0600 %{SOURCE2} %{buildroot}/etc/sysconfig/homepage
install -D -m 0644 %{SOURCE1} %{buildroot}/usr/lib/systemd/system/homepage.service
install -D -m 0644 %{SOURCE3} %{buildroot}%{_licensedir}/%{name}/LICENSE

%pre
getent group homepage >/dev/null || groupadd -r homepage
getent passwd homepage >/dev/null || useradd -r -g homepage -d /var/lib/homepage -s /sbin/nologin -c "Homepage dashboard" homepage

%post
if [ -d /run/systemd/system ]; then
    systemctl daemon-reload || :
    if [ "$1" -eq 1 ]; then
        systemctl enable --now homepage.service ||
            echo "Check systemctl status homepage.service before use." >&2
    else
        systemctl try-restart homepage.service || :
    fi
elif [ "$1" -eq 1 ]; then
    systemctl --root=/ enable homepage.service || :
fi

%preun
if [ "$1" -eq 0 ]; then
    systemctl disable --now homepage.service >/dev/null 2>&1 || :
fi

%postun
systemctl daemon-reload >/dev/null 2>&1 || :

%files
%license %{_licensedir}/%{name}/LICENSE
/usr/lib/homepage
/usr/lib/systemd/system/homepage.service
%dir %attr(0750,root,homepage) /etc/homepage
%config(noreplace) %attr(0640,root,homepage) /etc/homepage/*
%config(noreplace) %attr(0600,root,root) /etc/sysconfig/homepage
