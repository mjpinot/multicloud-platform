# syntax=docker/dockerfile:1
# Spring Boot layered-jar build.
# Why layers: Spring Boot's layered jar splits dependencies (rarely change),
# Spring Boot internals (change per Boot release), snapshot deps, and application
# code (changes every commit). Docker caches each as a separate layer, so a code-only
# change produces a ~1 MB push instead of a ~200 MB push.
FROM eclipse-temurin:21-jdk-alpine AS build
WORKDIR /app
COPY .mvn/ .mvn/
COPY mvnw pom.xml ./
# Download deps under BuildKit cache mount — not stored in the image layer
RUN --mount=type=cache,target=/root/.m2 ./mvnw dependency:go-offline -q
COPY src ./src
RUN --mount=type=cache,target=/root/.m2 ./mvnw -DskipTests package -q

FROM eclipse-temurin:21-jdk-alpine AS extractor
WORKDIR /app
COPY --from=build /app/target/*.jar app.jar
RUN java -Djarmode=layertools -jar app.jar extract

# --- runtime stage --------------------------------------------------------
FROM eclipse-temurin:21-jre-alpine AS runtime
ENV SPRING_PROFILES_ACTIVE=prod \
    PORT=8080

RUN addgroup -g 1001 -S app && adduser -u 1001 -S app -G app \
    && mkdir -p /app && chown app:app /app

WORKDIR /app
# Layers in descending order of change frequency: least-changed first
COPY --from=extractor --chown=app:app /app/dependencies/ ./
COPY --from=extractor --chown=app:app /app/spring-boot-loader/ ./
COPY --from=extractor --chown=app:app /app/snapshot-dependencies/ ./
COPY --from=extractor --chown=app:app /app/application/ ./

USER app
EXPOSE 8080
HEALTHCHECK --interval=20s --timeout=5s --retries=3 \
  CMD wget -qO- http://localhost:8080/actuator/health/liveness || exit 1

ENTRYPOINT ["java","-XX:+UseContainerSupport","-XX:MaxRAMPercentage=75.0", \
            "-Djava.security.egd=file:/dev/./urandom", \
            "org.springframework.boot.loader.launch.JarLauncher"]
