# Homepage stable RPMs

This is the packaging branch of the unofficial [Homepage](https://gethomepage.dev/) RPM distribution for Rocky Linux 10, RHEL 10 and Fedora with Node.js 24. Both x86_64 and aarch64 are built from the same upstream stable commit.

Before the first signed release the catalog is empty. GitHub Actions builds produce temporary test artifacts. Only published releases and the signed catalog on [rpm-builds](https://github.com/earth4s/homepage/tree/rpm-builds) are intended for distribution.

- [Upstream source](https://github.com/gethomepage/homepage)
- [Development mirror](https://github.com/earth4s/homepage/tree/dev)
- [Build workflow](https://github.com/earth4s/homepage/actions/workflows/rpm.yml)
- [Signing, publication and service setup](docs/operations.md)

The packaging, automation and tests were adapted from [KavitaRPM](https://github.com/earth4s/KavitaRPM) with AI assistance. They are maintained separately from the upstream project.
