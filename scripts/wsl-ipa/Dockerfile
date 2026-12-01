FROM swift:6.4.2-noble

ARG UBUNTU_MIRROR=https://mirrors.ustc.edu.cn/ubuntu/
RUN sed -i -e "s|^URIs: .*|URIs: ${UBUNTU_MIRROR}|" -e 's/^Components:.*/Components: main/' /etc/apt/sources.list.d/ubuntu.sources \
    && apt-get update -o Acquire::Retries=2 \
    && apt-get install -y --no-install-recommends python3 zip xz-utils \
    && rm -rf /var/lib/apt/lists/*

COPY xtool-x86_64.AppImage /tmp/xtool.AppImage
RUN echo '512fce299d48b0c59e7bd32787a07ecd018d61a529ed17757b9019d709a667fd  /tmp/xtool.AppImage' | sha256sum -c - \
    && chmod +x /tmp/xtool.AppImage \
    && cd /opt && /tmp/xtool.AppImage --appimage-extract > /dev/null \
    && mv squashfs-root xtool \
    && ln -s /opt/xtool/AppRun /usr/local/bin/xtool \
    && rm /tmp/xtool.AppImage
