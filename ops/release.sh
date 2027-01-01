#!/usr/bin/env bash
# Publica un servicio desde tu Mac, sin GitHub Actions: pruebas → imagen linux/arm64 → ECR → deploy.sh en el servidor por SSM.
# Hace lo mismo que los workflows release.yml / deploy.yml. Guía: docs/DESPLIEGUE_MANUAL.md
#
#   ops/release.sh <servicio> <version>                    publica main
#   ops/release.sh <servicio> <version> --sin-pruebas      igual, sin ejecutar las pruebas
#   ops/release.sh <servicio> <version> --solo-desplegar   la imagen ya está en ECR (también sirve para revertir)
#
# Servicios: management-api commerce-api einvoicing-api stuvpayments-api stuverp-api cx-api manager-web einvoicing-web stuverp-web cx-web stuvpayments-web stuvcommerce-web
# Requisitos: git, docker en marcha, aws con sesión iniciada y JDK 25 (backends); las webs usan JDK 17 (manager) o 21 (einvoicing, cx) y Node 22 (cx: Node 24).
# Variables: REPOS_DIR (carpeta con los repos; por defecto, la que contiene stuvvion-infra), AWS_REGION, APP_INSTANCE_ID.
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
INSTANCE="${APP_INSTANCE_ID:-i-0d351ee8cdc505bdc}"
REPOS_DIR="${REPOS_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"

die() { echo "ERROR: $1" >&2; exit 1; }
step() { printf '\n== %s ==\n' "$1"; }

[ $# -ge 2 ] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
SVC="$1"; VERSION="${2#v}"; shift 2
TESTS=1; BUILD=1
for a in "$@"; do
  case "$a" in
    --sin-pruebas) TESTS=0;;
    --solo-desplegar) BUILD=0;;
    *) die "opción desconocida: $a";;
  esac
done
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "la versión debe ser X.Y.Z (recibí '$VERSION')"

case "$SVC" in
  management-api) REPO=management;     IMAGE=management-api;   KIND=api;;
  commerce-api)   REPO=stuvcommerce;   IMAGE=stuvcommerce-api; KIND=api;;
  einvoicing-api) REPO=einvoicing;     IMAGE=einvoicing-api;   KIND=api;;
  stuvpayments-api) REPO=stuvpayments-api; IMAGE=stuvpayments-api; KIND=api;;
  stuverp-api)    REPO=stuverp;        IMAGE=stuverp-api;      KIND=api;;
  stuverp-web)    REPO=stuverp-app;    IMAGE=stuverp-web;      KIND=web;;
  cx-api)         REPO=stuv-enterprise-cx; IMAGE=stuv-enterprise-cx; KIND=api;;
  stuvpayments-web) REPO=stuvpayments-app; IMAGE=stuvpayments-web; KIND=wasm;;
  stuvcommerce-web) REPO=stuvcommerceapp; IMAGE=stuvcommerce-web; KIND=wasm;;
  cx-web)         REPO=stuv-enterprise-cx-app; IMAGE=stuv-enterprise-cx-web; KIND=react;;
  manager-web)    REPO=manager;        IMAGE=manager-web;      KIND=web;;
  einvoicing-web) REPO=einvoicing-app; IMAGE=einvoicing-web;   KIND=web;;
  *) die "servicio no soportado: $SVC";;
esac

ACCOUNT=$(aws sts get-caller-identity --query Account --output text) || die "no hay sesión de AWS: inicia sesión con tu perfil y repite"
REGISTRY="$ACCOUNT.dkr.ecr.$REGION.amazonaws.com"
URI="$REGISTRY/stuvvion/$IMAGE:$VERSION"

in_ecr() {
  local out
  if out=$(aws ecr describe-images --region "$REGION" --repository-name "stuvvion/$IMAGE" --image-ids "imageTag=$VERSION" 2>&1); then return 0; fi
  case "$out" in *ImageNotFoundException*) return 1;; *) die "no pude consultar ECR: $out";; esac
}

if [ "$BUILD" = 1 ]; then
  DIR="$REPOS_DIR/$REPO"
  step "1/4 Código: $REPO"
  [ -d "$DIR/.git" ] || die "no existe $DIR. Clónalo: git clone https://github.com/stuvvion-corp/$REPO \"$DIR\""
  cd "$DIR"
  [ -z "$(git status --porcelain)" ] || die "$DIR tiene cambios sin guardar"
  [ "$(git rev-parse --abbrev-ref HEAD)" = main ] || die "$DIR no está en main"
  git pull --ff-only origin main
  COMMIT=$(git rev-parse HEAD)
  [ "$COMMIT" = "$(git rev-parse FETCH_HEAD)" ] || die "tu main tiene commits que no están en GitHub: súbelos antes"
  git log -1 --format='%h %s'
  if in_ecr; then die "la versión $VERSION ya existe en ECR y no se puede reemplazar: usa la siguiente, o --solo-desplegar"; fi

  step "2/4 Pruebas y compilación"
  if [ "$KIND" = api ]; then
    if [ "$TESTS" = 1 ]; then
      # El ERP no tiene la tarea integrationTest: sus pruebas con PostgreSQL van en `test`.
      if [ "$REPO" = stuverp ]; then ./gradlew clean test; else ./gradlew clean test integrationTest; fi
    else echo "pruebas omitidas (--sin-pruebas)"; fi
  elif [ "$KIND" = wasm ]; then
    if [ "$TESTS" = 1 ]; then ./gradlew :sharedLogic:jvmTest :sharedUI:jvmTest; else echo "pruebas omitidas (--sin-pruebas)"; fi
    # La web de Payments lleva escritas las direcciones de producción (gradle.properties de su repo).
    if [ "$REPO" = stuvpayments-app ]; then ./gradlew clean :webApp:wasmJsBrowserDistribution -Pstuvvion.env=prod
    else ./gradlew clean :webApp:wasmJsBrowserDistribution; fi
  elif [ "$KIND" = react ]; then
    if [ "$TESTS" = 1 ]; then ./gradlew :sharedLogic:jvmTest :sharedScreens:jvmTest; else echo "pruebas omitidas (--sin-pruebas)"; fi
    ./gradlew :sharedScreens:jsProductionLibraryCompileSync
    (cd webApp && rm -rf dist && npm ci && { [ "$TESTS" = 0 ] || npm test; } && npm run build)
    [ -f webApp/dist/index.html ] || die "la web no generó webApp/dist/index.html"
  else
    if [ "$TESTS" = 1 ]; then ./gradlew :sharedLogic:allTests; else echo "pruebas omitidas (--sin-pruebas)"; fi
    ./gradlew :sharedLogic:jsBrowserDevelopmentLibraryDistribution
    npm ci
    npm run build
    [ -f webApp/dist/index.html ] || die "la web no generó webApp/dist/index.html"
  fi

  step "3/4 Imagen linux/arm64 → ECR"
  aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"
  # La etiqueta con el commit permite saber después qué código contiene cada versión. JAVA_VERSION solo existe en los Dockerfile de los backends.
  if [ "$KIND" = api ]; then
    docker buildx build --platform linux/arm64 --build-arg JAVA_VERSION=25 --label "org.opencontainers.image.revision=$COMMIT" -t "$URI" --push .
  else
    docker buildx build --platform linux/arm64 --label "org.opencontainers.image.revision=$COMMIT" -t "$URI" --push .
  fi
else
  in_ecr || die "la versión $VERSION no está en ECR"
fi

step "4/4 Despliegue de $SVC $VERSION"
CMD_ID=$(aws ssm send-command --region "$REGION" --instance-ids "$INSTANCE" --document-name AWS-RunShellScript \
  --comment "deploy $SVC $VERSION" --parameters "commands=[\"sudo -u ubuntu /opt/stuvvion/scripts/deploy.sh $SVC $VERSION\"]" \
  --query Command.CommandId --output text)
# deploy.sh espera hasta 5 minutos a que el servicio quede sano; `aws ssm wait` se rinde antes.
STATUS=Pending
for _ in $(seq 1 "${POLL_TRIES:-90}"); do
  sleep "${POLL_SECONDS:-5}"
  STATUS=$(aws ssm get-command-invocation --region "$REGION" --command-id "$CMD_ID" --instance-id "$INSTANCE" --query Status --output text 2>/dev/null || echo Pending)
  case "$STATUS" in Pending|InProgress|Delayed) printf '.';; *) break;; esac
done
echo
aws ssm get-command-invocation --region "$REGION" --command-id "$CMD_ID" --instance-id "$INSTANCE" \
  --query '[StandardOutputContent,StandardErrorContent]' --output text | tail -20
[ "$STATUS" = Success ] || die "el despliegue terminó en estado $STATUS. Para volver atrás: ops/release.sh $SVC <version-anterior> --solo-desplegar"
echo "Listo: $SVC $VERSION está en producción."
