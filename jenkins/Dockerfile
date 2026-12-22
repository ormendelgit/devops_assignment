# Jenkins with the Docker CLI and the plugins this assignment needs
FROM jenkins/jenkins:lts-jdk17

USER root
# Docker CLI only. Jenkins uses the host's Docker engine through the mounted socket.
COPY --from=docker:27-cli /usr/local/bin/docker /usr/local/bin/docker
USER jenkins

COPY plugins.txt /usr/share/jenkins/ref/plugins.txt
RUN jenkins-plugin-cli --plugin-file /usr/share/jenkins/ref/plugins.txt

# Configuration as Code: admin user, Docker Hub credentials and the seed job
COPY casc/jenkins.yaml /casc/jenkins.yaml
ENV CASC_JENKINS_CONFIG=/casc/jenkins.yaml \
    JAVA_OPTS="-Djenkins.install.runSetupWizard=false"
