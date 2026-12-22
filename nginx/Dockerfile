# Start from the default official Nginx image and modify it
FROM nginx:1.27-alpine

# Where to proxy to. These can be changed at "docker run" time with -e.
ENV BACKEND_HOST=flask-app \
    BACKEND_PORT=5000

# The official image runs envsubst on /etc/nginx/templates/*.template at startup
# and writes the result to /etc/nginx/conf.d/. We replace the default site.
RUN rm -f /etc/nginx/conf.d/default.conf
COPY default.conf.template /etc/nginx/templates/default.conf.template

EXPOSE 80
