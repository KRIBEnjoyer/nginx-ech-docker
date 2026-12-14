# syntax=docker/dockerfile:1.7
ARG NGINX_VERSION
ARG OPENSSL_VERSION

FROM debian:trixie-slim AS builder

ARG NGINX_VERSION
ARG OPENSSL_VERSION
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
	&& apt-get install -y --no-install-recommends \
		build-essential \
		ca-certificates \
		ca-certificates \
		curl \
		git \
		libpcre2-dev \
		perl \
		tar \
		zlib1g-dev \
	&& rm -rf /var/lib/apt/lists/*

RUN set -eux; \
	test -n "${NGINX_VERSION}"; \
	test -n "${OPENSSL_VERSION}"; \
	mkdir -p /src; \
	curl -fsSLo /tmp/nginx.tar.gz "https://nginx.org/download/nginx-${NGINX_VERSION}.tar.gz"; \
	tar -xzf /tmp/nginx.tar.gz -C /src; \
	mv "/src/nginx-${NGINX_VERSION}" /src/nginx; \
	git clone --depth 1 --branch "openssl-${OPENSSL_VERSION}" \
		https://github.com/openssl/openssl.git /src/openssl; \
	cp -a /src/openssl /src/openssl-cli; \
	rm -f /tmp/nginx.tar.gz

RUN set -eux; \
	cd /src/nginx; \
	./configure \
		--prefix=/etc/nginx \
		--sbin-path=/usr/sbin/nginx \
		--modules-path=/usr/lib/nginx/modules \
		--conf-path=/etc/nginx/nginx.conf \
		--error-log-path=/var/log/nginx/error.log \
		--http-log-path=/var/log/nginx/access.log \
		--pid-path=/run/nginx.pid \
		--lock-path=/run/nginx.lock \
		--http-client-body-temp-path=/var/cache/nginx/client_temp \
		--http-proxy-temp-path=/var/cache/nginx/proxy_temp \
		--http-uwsgi-temp-path=/var/cache/nginx/uwsgi_temp \
		--http-scgi-temp-path=/var/cache/nginx/scgi_temp \
		--user=nginx \
		--group=nginx \
		--with-compat \
		--with-control-api \
		--with-file-aio \
		--with-threads \
		--with-http_addition_module \
		--with-http_auth_request_module \
		--with-http_dav_module \
		--with-http_flv_module \
		--with-http_gunzip_module \
		--with-http_gzip_static_module \
		--with-http_json_module \
		--with-http_mp4_module \
		--with-http_random_index_module \
		--with-http_realip_module \
		--with-http_secure_link_module \
		--with-http_slice_module \
		--with-http_ssl_module \
		--with-http_stub_status_module \
		--with-http_sub_module \
		--with-http_v2_module \
		--with-http_v3_module \
		--without-http_fastcgi_module \
		--with-stream \
		--with-stream_realip_module \
		--with-stream_ssl_module \
		--with-stream_ssl_preread_module \
		--with-openssl=/src/openssl \
		--with-openssl-opt=no-shared \
		--with-cc-opt="-O2 -fstack-protector-strong -D_FORTIFY_SOURCE=2" \
		--with-ld-opt="-Wl,-z,relro -Wl,-z,now"; \
	make -j"$(nproc)"

RUN set -eux; \
	cd /src/openssl-cli; \
	./Configure linux-aarch64 no-shared no-tests no-docs \
		--prefix=/usr/local --openssldir=/etc/ssl; \
	make -j"$(nproc)"; \
	test -x /src/openssl-cli/apps/openssl; \
	/src/openssl-cli/apps/openssl version; \
	/src/openssl-cli/apps/openssl ech -public_name ech-test.invalid -out /tmp/ech-test.pem; \
	groupadd --system nginx; \
	useradd --system --no-create-home --home-dir /nonexistent \
		--shell /usr/sbin/nologin --gid nginx nginx; \
	mkdir -p /var/log/nginx /var/cache/nginx /run /etc/nginx; \
	printf 'error_log stderr;\nevents { worker_connections 16; }\nhttp { ssl_ech_file /tmp/ech-test.pem; }\n' \
		> /tmp/ech-test.conf; \
	/src/nginx/objs/nginx -t -c /tmp/ech-test.conf

FROM debian:trixie-slim AS runtime

ARG NGINX_VERSION
ARG OPENSSL_VERSION
ENV DEBIAN_FRONTEND=noninteractive
ENV OPENSSL_CONF=/etc/ssl/openssl.cnf

RUN apt-get update \
	&& apt-get install -y --no-install-recommends \
		ca-certificates \
		libpcre2-8-0 \
		zlib1g \
	&& rm -rf /var/lib/apt/lists/* \
	&& groupadd --system nginx \
	&& useradd --system --no-create-home --home-dir /nonexistent \
		--shell /usr/sbin/nologin --gid nginx nginx \
	&& mkdir -p \
		/etc/nginx/conf.d \
		/usr/lib/nginx/modules \
		/var/cache/nginx/client_temp \
		/var/cache/nginx/proxy_temp \
		/var/cache/nginx/uwsgi_temp \
		/var/cache/nginx/scgi_temp \
		/var/log/nginx \
		/run \
	&& chown -R nginx:nginx /var/cache/nginx /var/log/nginx

COPY --from=builder /src/nginx/objs/nginx /usr/sbin/nginx
COPY --from=builder /src/nginx/conf/ /etc/nginx/
COPY --from=builder /src/openssl-cli/apps/openssl /usr/local/bin/openssl
COPY --from=builder /src/openssl-cli/apps/openssl.cnf /etc/ssl/openssl.cnf
COPY docker/nginx.conf /etc/nginx/nginx.conf

RUN set -eux; \
	chmod 0755 /usr/sbin/nginx /usr/local/bin/openssl; \
	nginx -V 2>&1 | tee /tmp/nginx-build.txt; \
	grep -F "nginx/${NGINX_VERSION}" /tmp/nginx-build.txt; \
	grep -F "built with OpenSSL ${OPENSSL_VERSION}" /tmp/nginx-build.txt; \
	grep -F -- "--with-http_v2_module" /tmp/nginx-build.txt; \
	grep -F -- "--with-http_v3_module" /tmp/nginx-build.txt; \
	grep -F -- "--with-control-api" /tmp/nginx-build.txt; \
	grep -F -- "--with-http_json_module" /tmp/nginx-build.txt; \
	! grep -F -- "--with-mail" /tmp/nginx-build.txt; \
	! grep -F -- "--with-http_fastcgi_module" /tmp/nginx-build.txt; \
	! ldd /usr/sbin/nginx | grep -E 'lib(ssl|crypto)\.so'; \
	openssl version | grep -F "OpenSSL ${OPENSSL_VERSION}"; \
	nginx -t

LABEL org.opencontainers.image.title="NGINX with ECH, HTTP/2 and HTTP/3"
LABEL org.opencontainers.image.description="NGINX built with OpenSSL ECH support"

STOPSIGNAL SIGQUIT
EXPOSE 443/tcp
EXPOSE 443/udp

CMD ["nginx", "-g", "daemon off;"]
