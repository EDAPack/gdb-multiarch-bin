#!/bin/sh -x

root=$(pwd)

#********************************************************************
#* Install required packages
#********************************************************************
if test $(uname -s) = "Linux"; then
    yum update -y
    yum install -y wget texinfo bison flex make gcc gcc-c++ git \
        python3 python3-devel expat-devel xz-devel zlib-devel \
        ncurses-devel gmp-devel mpfr-devel libmpc-devel

    if test -z $image; then
        image=linux
    fi
    
    # Make sure we have a python with development headers
    # Check if python3-config is available
    if ! command -v python3-config > /dev/null 2>&1; then
        # Try to use the system python if available
        if test -f /usr/bin/python3; then
            export PYTHON=/usr/bin/python3
        fi
    fi
    
    export PATH=/opt/python/cp312-cp312/bin:$PATH

    # GDB 18 uses PTRACE_{GET,SET}_THREAD_AREA from <sys/ptrace.h>, which
    # older glibc (2.17, manylinux2014) only defines in <asm/ptrace-abi.h>
    if test $(uname -m) = "x86_64" && \
        ! grep -q PTRACE_GET_THREAD_AREA /usr/include/sys/ptrace.h; then
        export CPPFLAGS="${CPPFLAGS} -DPTRACE_GET_THREAD_AREA=25 -DPTRACE_SET_THREAD_AREA=26"
    fi

    rls_plat=${image}
fi

#********************************************************************
#* Validate environment variables
#********************************************************************
if test -z $gdb_latest_rls; then
  echo "gdb_latest_rls not set"
  env
  exit 1
fi

#********************************************************************
#* Calculate version information
#********************************************************************
if test -z ${rls_version}; then
    rls_version=${gdb_latest_rls}

    if test "x${BUILD_NUM}" != "x"; then
        rls_version="${rls_version}.${BUILD_NUM}"
    fi
fi

gdb_tag="gdb-${gdb_latest_rls}-release"

echo "Building GDB version: ${gdb_latest_rls}"
echo "GDB tag: ${gdb_tag}"
echo "Release version: ${rls_version}"
echo "Platform: ${rls_plat}"

#********************************************************************
#* Download and extract GDB source
#********************************************************************
cd ${root}
rm -rf gdb-src
mkdir -p gdb-src
cd gdb-src

echo "Downloading GDB source..."
# ftp.gnu.org occasionally drops a connection; retry before giving up.
dl_ok=0
for attempt in 1 2 3 4 5; do
    rm -f gdb-${gdb_latest_rls}.tar.xz
    wget -q --timeout=60 https://ftp.gnu.org/gnu/gdb/gdb-${gdb_latest_rls}.tar.xz
    rc=$?
    if test $rc -eq 0; then
        dl_ok=1
        break
    fi
    echo "Download attempt ${attempt} failed (wget exit ${rc}), retrying..."
    sleep $((attempt * 15))
done
if test $dl_ok -ne 1; then
    echo "Failed to download GDB source"
    exit 1
fi

tar xf gdb-${gdb_latest_rls}.tar.xz
if test $? -ne 0; then
    echo "Failed to extract GDB source"
    exit 1
fi

cd gdb-${gdb_latest_rls}

#********************************************************************
#* Configure GDB
#********************************************************************
echo "Configuring GDB..."
mkdir -p ${root}/build
cd ${root}/build

echo "Configuring with --enable-targets=all for maximum architecture support"

# Configure GDB with all target architectures
# This includes x86, ARM, RISC-V, MIPS, PowerPC, Xtensa, and many more
# Disable Python for now to avoid python-devel dependency issues
# Disable simulator to avoid cross-compilation issues
# Disable TUI to avoid ncurses compatibility issues in older manylinux
# Use system gmp/mpfr libraries
${root}/gdb-src/gdb-${gdb_latest_rls}/configure \
    --prefix=${root}/release/gdb \
    --enable-targets=all \
    --disable-werror \
    --without-python \
    --disable-sim \
    --disable-tui \
    --with-expat \
    --with-lzma \
    --with-system-readline=no

if test $? -ne 0; then
    echo "Configure failed"
    exit 1
fi

#********************************************************************
#* Build GDB
#********************************************************************
echo "Building GDB..."
make -j$(nproc)
if test $? -ne 0; then
    echo "Build failed"
    exit 1
fi

#********************************************************************
#* Install GDB
#********************************************************************
echo "Installing GDB..."
make install
if test $? -ne 0; then
    echo "Install failed"
    exit 1
fi

#********************************************************************
#* Post-install cleanup
#********************************************************************
cd ${root}/release

# Strip binaries to reduce size
strip gdb/bin/* 2>/dev/null || true

# Remove unnecessary files
rm -rf gdb/share/info
rm -rf gdb/share/man

#********************************************************************
#* Create release tarball
#********************************************************************
cp ${root}/scripts/export.envrc gdb/
echo "Creating release tarball..."
tar czf gdb-multiarch-${rls_plat}-${rls_version}.tar.gz gdb
if test $? -ne 0; then
    echo "Failed to create tarball"
    exit 1
fi

echo "Build complete: gdb-multiarch-${rls_plat}-${rls_version}.tar.gz"

# Print GDB version and supported architectures
echo ""
echo "GDB built successfully:"
${root}/release/gdb/bin/gdb --version | head -n 1
echo ""
echo "Supported architectures:"
${root}/release/gdb/bin/gdb --configuration | grep -i "target" || echo "Configuration not available"
