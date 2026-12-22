// =====================================================================
// Job DSL seed script
// Run by the "seed-job" in Jenkins. It creates the 3 pipeline jobs.
// Every job pulls this GitHub repo and runs a Jenkinsfile from it.
// =====================================================================

// The seed job passes these in as build parameters
def repoUrl   = binding.variables.get('GIT_REPO_URL') ?: 'https://github.com/YOUR_GITHUB_USER/devops-home-assignment.git'
def gitBranch = binding.variables.get('REPO_BRANCH')  ?: 'main'

folder('home-assignment') {
    description('Jobs created by jenkins/seed.groovy (Job DSL plugin)')
}

def jobs = [
    [name: '1-build-flask-app',
     file: 'jenkins/Jenkinsfile.app',
     desc: 'Builds the Flask app image (lists running Docker containers) and pushes it to Docker Hub'],
    [name: '2-build-nginx-proxy',
     file: 'jenkins/Jenkinsfile.nginx',
     desc: 'Builds a modified Nginx image (proxy_pass to the Flask app + source IP headers) and pushes it to Docker Hub'],
    [name: '3-run-and-verify',
     file: 'jenkins/Jenkinsfile.deploy',
     desc: 'Runs both containers, exposes Nginx on 127.0.0.1 only, sends a test request and checks the answer'],
]

jobs.each { j ->
    pipelineJob("home-assignment/${j.name}") {
        description(j.desc)
        logRotator {
            numToKeep(20)
        }
        definition {
            cpsScm {
                scm {
                    git {
                        remote {
                            url(repoUrl)
                        }
                        branch(gitBranch)
                    }
                }
                scriptPath(j.file)
            }
        }
    }
}
