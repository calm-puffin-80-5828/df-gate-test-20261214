# Offline-delivery gate test image (Dark Factory rehearsal, 2026-12-14).
# Base image ships in vendor/base-images.tar.gz as local tag
# dfbase/runtime:pinned (upstream python:3.12-slim pinned by digest at
# bundle time; see PRIOR_WORK.md). Build via scripts/verify-offline.sh
# or the README commands so two builds produce the same image digest.
FROM dfbase/runtime:pinned
ARG SOURCE_DATE_EPOCH=1767225600
ENV SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH}
WORKDIR /app
COPY wheels/ /wheels/
RUN pip install --no-index --find-links=/wheels packaging==26.4 && rm -rf /wheels
COPY service.py test_service.py ./
EXPOSE 8080
HEALTHCHECK --interval=2s --timeout=3s --retries=15 \
  CMD python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=2)" || exit 1
CMD ["python3", "service.py"]
