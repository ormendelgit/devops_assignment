// Job 1: build the Flask image and push it to Docker Hub
pipeline {
    agent any

    environment {
        // Username/password credential stored in Jenkins (id: dockerhub-creds).
        // This gives us DOCKERHUB_USR and DOCKERHUB_PSW.
        DOCKERHUB  = credentials('dockerhub-creds')
        IMAGE_NAME = 'flask-docker-app'
    }

    stages {
        stage('Build image') {
            steps {
                sh '''
                    docker build \
                        -t $DOCKERHUB_USR/$IMAGE_NAME:$BUILD_NUMBER \
                        -t $DOCKERHUB_USR/$IMAGE_NAME:latest \
                        app/
                '''
            }
        }

        stage('Push to Docker Hub') {
            steps {
                sh '''
                    echo "$DOCKERHUB_PSW" | docker login -u "$DOCKERHUB_USR" --password-stdin
                    docker push $DOCKERHUB_USR/$IMAGE_NAME:$BUILD_NUMBER
                    docker push $DOCKERHUB_USR/$IMAGE_NAME:latest
                '''
            }
        }
    }

    post {
        always {
            sh 'docker logout || true'
        }
    }
}
