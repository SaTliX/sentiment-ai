pipeline {
    agent any

    environment {
        IMAGE_NAME = 'sentiment-ai'
        REGISTRY = 'ghcr.io/satlix'
        // Tool images are pinned so a new upstream release cannot change the pipeline silently.
        SONAR_SCANNER_IMAGE = 'sonarsource/sonar-scanner-cli:12.5.0.4351_8.5.0'
        TRIVY_IMAGE = 'aquasec/trivy:0.77.0'
        CURL_IMAGE = 'curlimages/curl:8.23.0'
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
                sh 'git log --oneline -5'
                sh 'echo "IMAGE_TAG=$(git rev-parse --short HEAD)"'
            }
        }

        stage('Lint') {
            steps {
                sh '''
                    docker build --target test -t ${IMAGE_NAME}:test .
                    docker run --rm ${IMAGE_NAME}:test flake8 src/ tests/ --max-line-length=100
                '''
            }
        }

        stage('IaC Validate') {
            steps {
                dir('infra') {
                    sh 'terraform init -backend=false -input=false'
                    sh 'terraform fmt -check'
                    sh 'terraform validate'
                }
            }
        }

        stage('Build & Test') {
            steps {
                sh '''
                    IMAGE_TAG=$(git rev-parse --short HEAD)
                    echo "Building image with tag: ${IMAGE_TAG}"

                    # Tests run in the "test" stage image; only the "runtime" stage is shipped.
                    docker rm -f test-runner 2>/dev/null || true
                    set +e
                    docker run \
                        -e CI=true \
                        --name test-runner \
                        ${IMAGE_NAME}:test \
                        pytest tests/ -v \
                        --cov=src \
                        --cov-report=xml:/tmp/coverage.xml \
                        --cov-report=term-missing \
                        --cov-fail-under=90
                    TEST_EXIT_CODE=$?
                    set -e

                    docker cp test-runner:/tmp/coverage.xml ./coverage.xml 2>/dev/null || true
                    docker rm -f test-runner 2>/dev/null || true
                    [ "$TEST_EXIT_CODE" -eq 0 ] || exit $TEST_EXIT_CODE

                    # Known vulnerabilities in the runtime dependencies stop the build.
                    docker run --rm ${IMAGE_NAME}:test pip-audit -r requirements.txt --progress-spinner off

                    docker build --target runtime -t ${IMAGE_NAME}:${IMAGE_TAG} .
                    docker tag ${IMAGE_NAME}:${IMAGE_TAG} ${IMAGE_NAME}:latest
                '''
            }
            post {
                failure {
                    echo 'Tests failed, coverage under 90% or vulnerable dependency'
                }
            }
        }

        stage('SonarQube Analysis') {
            environment {
                SONARQUBE_TOKEN = credentials('sonar-token')
            }
            steps {
                withSonarQubeEnv('sonarqube') {
                    sh '''
                        docker run --rm \
                            --network cicd-network \
                            --volumes-from jenkins \
                            -w "$WORKSPACE" \
                            -e SONAR_HOST_URL="$SONAR_HOST_URL" \
                            -e SONAR_TOKEN="$SONARQUBE_TOKEN" \
                            ${SONAR_SCANNER_IMAGE} \
                            sonar-scanner \
                            -Dsonar.projectKey=sentiment-ai \
                            -Dsonar.projectName=SentimentAI \
                            -Dsonar.projectBaseDir="$WORKSPACE" \
                            -Dsonar.sources=src \
                            -Dsonar.python.version=3.12 \
                            -Dsonar.python.coverage.reportPaths=coverage.xml \
                            -Dsonar.sourceEncoding=UTF-8 \
                            -Dsonar.scanner.metadataFilePath=$WORKSPACE/report-task.txt
                    '''
                }
            }
        }

        stage('Quality Gate') {
            steps {
                timeout(time: 15, unit: 'MINUTES') {
                    waitForQualityGate abortPipeline: true
                }
            }
        }

        stage('Security Scan') {
            steps {
                // Blocking: a fixable HIGH or CRITICAL vulnerability, or a secret
                // baked into the image, stops the pipeline before the push.
                sh '''
                    docker run --rm \
                        -v /var/run/docker.sock:/var/run/docker.sock \
                        -v trivy-cache:/root/.cache/trivy \
                        ${TRIVY_IMAGE} image \
                        --scanners vuln,secret \
                        --severity HIGH,CRITICAL \
                        --ignore-unfixed \
                        --exit-code 1 \
                        --format table \
                        ${IMAGE_NAME}:$(git rev-parse --short HEAD)
                '''
            }
            post {
                failure {
                    echo 'Fixable HIGH/CRITICAL vulnerability or secret found in the image: not pushed.'
                }
            }
        }

        stage('Push') {
            steps {
                withCredentials([usernamePassword(
                    credentialsId: 'github-token',
                    usernameVariable: 'REGISTRY_USER',
                    passwordVariable: 'REGISTRY_PASS'
                )]) {
                    sh '''
                        IMAGE_TAG=$(git rev-parse --short HEAD)
                        echo "Pushing image with tag: ${IMAGE_TAG}"

                        echo "${REGISTRY_PASS}" | docker login ghcr.io -u "${REGISTRY_USER}" --password-stdin

                        docker tag ${IMAGE_NAME}:${IMAGE_TAG} ${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}
                        docker push ${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}

                        docker tag ${IMAGE_NAME}:${IMAGE_TAG} ${REGISTRY}/${IMAGE_NAME}:latest
                        docker push ${REGISTRY}/${IMAGE_NAME}:latest
                    '''
                }
            }
        }

        stage('IaC Apply') {
            steps {
                dir('infra') {
                    withCredentials([string(credentialsId: 'grafana-admin-password', variable: 'TF_VAR_grafana_admin_password')]) {
                    sh '''
                        IMAGE_TAG=$(git rev-parse --short HEAD)
                        echo "Terraform apply with image_tag=${IMAGE_TAG}"

                        terraform init -input=false
                        terraform apply -auto-approve -var="image_tag=${IMAGE_TAG}"
                    '''
                    }
                }
            }
        }

        stage('Deploy Staging') {
            steps {
                echo "Checking the staging deployment (managed by Terraform)..."
                sh '''
                    sleep 5
                    docker run --rm --network cicd-network ${CURL_IMAGE} -f http://sentiment-staging:8000/health || exit 1
                    echo "Staging available on http://127.0.0.1:8001"
                '''
            }
        }
        stage('Smoke Test') {
            steps {
                sh '''
                    curl_net() { docker run --rm --network cicd-network ${CURL_IMAGE} "$@"; }
                    curl_net -f http://sentiment-staging:8000/health || exit 1
                    echo "/health OK"
                    curl_net -sf -X POST -H 'Content-Type: application/json' -d '{"text": "super"}' \
                        http://sentiment-staging:8000/predict | grep -q POSITIVE || exit 1
                    echo "/predict OK"
                    curl_net -s http://sentiment-staging:8000/metrics | grep -q sentiment_predictions_total || exit 1
                    echo "/metrics OK"
                    curl_net -f http://grafana:3000/api/health || exit 1
                    echo "Grafana OK"
                    # Prometheus must actually scrape the API and have loaded the alert rules.
                    for i in $(seq 1 12); do
                        curl_net -s 'http://prometheus:9090/api/v1/query?query=up%7Bjob%3D%22sentiment-ai%22%7D' \
                            | grep -Eq '"value":.[0-9.]+,"1"' && break
                        [ "$i" -eq 12 ] && { echo "Prometheus does not scrape the API"; exit 1; }
                        sleep 5
                    done
                    echo "Prometheus scrape OK"
                    curl_net -s http://prometheus:9090/api/v1/rules | grep -q HighErrorRate || exit 1
                    echo "Alert rules loaded"
                '''
            }
            post {
                failure {
                    sh 'docker logs prometheus || true'
                    sh 'docker logs sentiment-staging || true'
                    echo 'Smoke test failed: see the logs above'
                }
            }
        }
    }

    post {
        always {
            sh 'docker rm -f test-runner 2>/dev/null || true'
        }
        success {
            sh '''
                IMAGE_TAG=$(git rev-parse --short HEAD)
                echo "Pipeline succeeded. Image: ${REGISTRY}/${IMAGE_NAME}:${IMAGE_TAG}"
            '''
        }
        failure {
            echo 'Pipeline failed: see the logs above.'
        }
    }
}