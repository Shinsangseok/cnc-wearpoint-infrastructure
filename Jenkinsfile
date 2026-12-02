def sourceBranch = 'main'
def sourceCredentialsId = ''
def zotCredentialsId = '' // HTTP lab: do not transmit credentials in cleartext

def images = [
    [name: 'database', context: 'database', file: 'Containerfile.db'],
    [name: 'mlflow', context: 'mlflow', file: 'Containerfile.mlflow'],
    [name: 'serve', context: 'backend/ml/serving', file: 'Containerfile.serving'],
    [name: 'app', context: 'backend', file: 'Containerfile.app'],
    [name: 'frontend', context: 'frontend', file: 'Containerfile.frontend']
]

pipeline {
    agent {
        label "${env.CHANGE_ID || (env.BRANCH_NAME && env.BRANCH_NAME != 'main') ? 'buildah' : (params.BUILD_NODE ?: 'buildah')}"
    }

    options {
        skipDefaultCheckout()
        disableConcurrentBuilds()
        timeout(time: 45, unit: 'MINUTES')
    }

    parameters {
        choice(
            name: 'BUILD_NODE',
            choices: ['buildah', 'built-in'],
            description: 'Node for main builds. PRs and other branches use the buildah node.'
        )
        string(name: 'ZOT_REGISTRY_HOST', defaultValue: 'registry.example.com:5000', description: 'Team Zot registry host[:port], without scheme or path.', trim: true)
        string(name: 'ZOT_REPOSITORY_PREFIX', defaultValue: 'lab', description: 'Team registry repository prefix (e.g. aim only if assigned).', trim: true)
        booleanParam(name: 'PUBLISH_IMAGES', defaultValue: false, description: 'Enable only after confirming registry write permission and assigned prefix.')
        booleanParam(name: 'DEPLOY_TO_K8S', defaultValue: false, description: 'Explicitly enable Kubernetes deployment after registry push.')
    }

    environment {
        SOURCE_URL = 'http://cloud-312-5e13d20c-6e4774.lab.terminal-lab.kr/gitea/vanilla-3tier-arch.git'
        ZOT_HOST = "${params.ZOT_REGISTRY_HOST ?: ''}"
        ZOT_PREFIX = "${params.ZOT_REPOSITORY_PREFIX ?: ''}"
        KUBE_NAMESPACE = 'dev'
        TLS_VERIFY = 'false' // Confirmed HTTP-only lab endpoint
    }

    stages {
        stage('Check build node') {
            steps {
                script {
                    if (env.ZOT_HOST != 'registry.example.com:5000') {
                        error 'This HTTP lab configuration is restricted to registry.example.com:5000.'
                    }
                    if (params.DEPLOY_TO_K8S && !params.PUBLISH_IMAGES) {
                        error 'Deployment requires PUBLISH_IMAGES.'
                    }
                    if (!(env.ZOT_HOST ==~ /[A-Za-z0-9.-]+(:[0-9]+)?/)) {
                        error 'Set ZOT_REGISTRY_HOST to the actual registry host[:port].'
                    }
                    if (!(env.ZOT_PREFIX ==~ /[a-z0-9]+([._-][a-z0-9]+)*(\/[a-z0-9]+([._-][a-z0-9]+)*)*/)) {
                        error 'Set ZOT_REPOSITORY_PREFIX to the assigned repository prefix.'
                    }
                }
                sh '''
                    set -eu
                    command -v git
                    if ! command -v buildah; then
                        echo 'Buildah is required on the selected Linux node.' >&2
                        exit 1
                    fi
                    buildah version
                    buildah info >/dev/null
                '''
            }
        }

        stage('Checkout and validate build inputs') {
            steps {
                script {
                    dir('source') {
                        deleteDir()
                        if (env.BRANCH_NAME || env.CHANGE_ID) {
                            checkout scm
                        } else {
                            def checkoutArgs = [url: env.SOURCE_URL, branch: sourceBranch]
                            if (sourceCredentialsId) {
                                checkoutArgs.credentialsId = sourceCredentialsId
                            }
                            git(checkoutArgs)
                        }

                        def revision = env.CHANGE_ID
                            ? "PR #${env.CHANGE_ID} (${env.CHANGE_BRANCH} -> ${env.CHANGE_TARGET})"
                            : (env.BRANCH_NAME ?: sourceBranch)

                        images.each { image ->
                            def path = "${image.context}/${image.file}"
                            if (!fileExists(path)) {
                                error "Missing ${path} in ${env.SOURCE_URL} (${revision})"
                            }
                        }

                        env.IMAGE_TAG = sh(returnStdout: true, script: '''
                            set -eu
                            commit=$(git rev-parse HEAD)
                            job_hash=$(printf '%s\\n%s\\n' "${JENKINS_URL:-}" "$JOB_NAME" | git hash-object --stdin)
                            printf '%s-%s-%s\\n' "$commit" "$job_hash" "$BUILD_NUMBER"
                        ''').trim()

                        echo "Source: ${env.SOURCE_URL} (${revision}), commit ${env.IMAGE_TAG.split('-')[0]}"
                    }
                }
            }
        }

        stage('Build OCI images') {
            steps {
                script {
                    dir('source') {
                        images.each { image ->
                            echo "Building ${image.name} from ${image.context}/${image.file}"
                            dir(image.context) {
                                withEnv(["IMAGE_NAME=${image.name}", "BUILD_FILE=${image.file}"]) {
                                    sh '''
                                        set -eu
                                        buildah build --format oci \\
                                            --file "./$BUILD_FILE" \\
                                            --tag "localhost/ci-$ZOT_PREFIX/$IMAGE_NAME:$IMAGE_TAG" \\
                                            .
                                    '''
                                }
                            }
                        }
                    }
                }
            }
        }

        stage('Push images to Zot') {
            when {
                expression { params.PUBLISH_IMAGES && !env.CHANGE_ID && (!env.BRANCH_NAME || env.BRANCH_NAME == 'main') }
            }
            steps {
                script {
                    dir('zot-output') {
                        deleteDir()
                        def publish = {
                            withEnv(["IMAGE_NAMES=${images.collect { it.name }.join(' ')}"]) {
                                sh '''
                                    set +x
                                    set -eu
                                    umask 077
                                    auth_dir=$(mktemp -d)
                                    trap 'rm -f -- "$auth_dir/auth.json" "$auth_dir/digest"; rmdir -- "$auth_dir"' EXIT
                                    auth_file="$auth_dir/auth.json"
                                    printf '{"auths":{}}\\n' > "$auth_file"

                                    if [ -n "${ZOT_USER:-}" ]; then
                                        printf '%s\\n' "$ZOT_PASSWORD" | buildah login \\
                                            --authfile "$auth_file" --tls-verify="$TLS_VERIFY" \\
                                            --username "$ZOT_USER" --password-stdin "$ZOT_HOST"
                                    fi
                                    unset ZOT_USER ZOT_PASSWORD

                                    : > images.txt
                                    for name in $IMAGE_NAMES; do
                                        repository="$ZOT_HOST/$ZOT_PREFIX/$name"
                                        tagged="$repository:$IMAGE_TAG"
                                        buildah push --tls-verify="$TLS_VERIFY" --authfile "$auth_file" \\
                                            --digestfile "$auth_dir/digest" \\
                                            "localhost/ci-$ZOT_PREFIX/$name:$IMAGE_TAG" \\
                                            "docker://$tagged"
                                        digest=$(cat "$auth_dir/digest")
                                        printf '%s  %s@%s\\n' "$tagged" "$repository" "$digest" >> images.txt
                                    done

                                    cat images.txt
                                '''
                            }
                        }

                        if (zotCredentialsId && env.TLS_VERIFY == 'false') {
                            error 'Refusing to send registry credentials over HTTP.'
                        }
                        if (zotCredentialsId) {
                            withCredentials([usernamePassword(
                                credentialsId: zotCredentialsId,
                                usernameVariable: 'ZOT_USER',
                                passwordVariable: 'ZOT_PASSWORD'
                            )]) {
                                publish()
                            }
                        } else {
                            withEnv(['ZOT_USER=', 'ZOT_PASSWORD=']) {
                                publish()
                            }
                        }
                    }
                }
                archiveArtifacts artifacts: 'zot-output/images.txt'
            }
        }

        stage('Deploy to Kubernetes') {
            when {
                expression {
                    params.DEPLOY_TO_K8S && params.PUBLISH_IMAGES && !env.CHANGE_ID && (!env.BRANCH_NAME || env.BRANCH_NAME == 'main') &&
                        fileExists('source/deploy-pod.yaml')
                }
            }
            steps {
                script {
                    def manifest = readFile(file: 'source/deploy-pod.yaml', encoding: 'UTF-8')
                    readFile('zot-output/images.txt').readLines().each { line ->
                        def digestRef = line.tokenize()[1]
                        def imageName = digestRef.substring(
                            digestRef.lastIndexOf('/') + 1, digestRef.indexOf('@')
                        )
                        manifest = manifest.replace("__IMAGE_${imageName.toUpperCase()}__".toString(), digestRef)
                    }

                    if (manifest.find(/__IMAGE_[A-Z0-9_]+__/)) {
                        error 'deploy-pod.yaml contains an image placeholder without a matching Zot image.'
                    }

                    def renderedPath = 'zot-output/deploy-pod.rendered.yaml'
                    try {
                        writeFile file: renderedPath, text: manifest, encoding: 'UTF-8'
                        withCredentials([file(credentialsId: 'kubeconfig-dev', variable: 'KUBECONFIG')]) {
                            sh '''
                                set -eu
                                command -v kubectl
                                kubectl --namespace "$KUBE_NAMESPACE" apply --dry-run=server -f zot-output/deploy-pod.rendered.yaml
                                kubectl --namespace "$KUBE_NAMESPACE" apply -f zot-output/deploy-pod.rendered.yaml
                            '''
                        }
                    } finally {
                        sh 'rm -f zot-output/deploy-pod.rendered.yaml'
                    }
                }
            }
        }
    }

    post {
        cleanup {
            script {
                if (env.IMAGE_TAG) {
                    withEnv(["IMAGE_NAMES=${images.collect { it.name }.join(' ')}"]) {
                        sh '''
                            for name in $IMAGE_NAMES; do
                                image="localhost/ci-$ZOT_PREFIX/$name:$IMAGE_TAG"
                                if buildah inspect --type image "$image" >/dev/null 2>&1; then
                                    buildah rmi "$image" || printf 'Could not remove %s\\n' "$image" >&2
                                fi
                            done
                        '''
                    }
                }
            }
        }
    }
}
