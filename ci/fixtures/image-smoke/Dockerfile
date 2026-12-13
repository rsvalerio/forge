# The image test-self runs image-smoke against: busybox httpd answering /healthz, with a
# Docker HEALTHCHECK. HEALTHY=false builds one whose HEALTHCHECK never passes.
FROM busybox:1.37.0@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec
ARG HEALTHY=true
ENV HEALTHY=${HEALTHY}
RUN mkdir -p /www && echo ok >/www/healthz
EXPOSE 8080
HEALTHCHECK --interval=1s --timeout=2s --retries=3 CMD [ "$HEALTHY" = true ] && wget -qO- http://127.0.0.1:8080/healthz
CMD ["httpd", "-f", "-p", "8080", "-h", "/www"]
