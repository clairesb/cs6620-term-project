# Claude wrote me this dockerfile

FROM node:22-alpine

ENV NODE_ENV=production
ENV SERVICE_NAME=sast
ARG GIT_SHA=unknown
ENV GIT_SHA=$GIT_SHA

WORKDIR /app

COPY package.json package-lock.json ./
COPY audit/package*.json audit/
COPY sast/backend/package*.json sast/backend/
RUN npm ci --omit=dev --workspace=sast/backend --include-workspace-root \
    && npm cache clean --force

COPY audit/ audit/
COPY sast/backend/ sast/backend/

# Run as the unprivileged "node" user that ships with the image
USER node

EXPOSE 3000
CMD ["node", "sast/backend/server.js"]
