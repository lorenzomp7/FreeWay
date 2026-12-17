# Server API di FreeWay (server.mjs): stessa immagine sulla VM Oracle e su Render.
# Solo la libreria standard di Node: nessuna dipendenza da installare.
FROM node:22-alpine
WORKDIR /app
COPY auth.mjs firestore.mjs foto.mjs here.mjs limits.mjs server.mjs standby.mjs worker.mjs ./
RUN mkdir -p /data && chown node:node /data
ENV PORT=8787 DATA_DIR=/data NODE_ENV=production
# file leggibili dall'utente dell'app qualunque sia il loro modo sulla VM (cancello delle chiavi, repo GateVM)
RUN chmod -R a+rX /app
USER node
EXPOSE 8787
HEALTHCHECK --interval=60s --timeout=5s --retries=3 \
  CMD wget -qO- "http://127.0.0.1:${PORT}/health" >/dev/null || exit 1
CMD ["node", "server.mjs"]
