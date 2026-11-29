# syntax=docker/dockerfile:1
# Один Dockerfile на все сервисы, нужный модуль выбирается аргументом:
#   docker build --build-arg MODULE=user-service -t events-user-service .
# Стадия build не зависит от MODULE, поэтому при сборке всех девяти образов подряд
# Maven отрабатывает один раз, а остальные образы берут его результат из кэша.

FROM docker.io/library/maven:3.9-eclipse-temurin-25 AS build
WORKDIR /src
COPY . .
RUN --mount=type=cache,target=/root/.m2 mvn -B -q package -Dmaven.test.skip=true

FROM docker.io/library/eclipse-temurin:25-jre
ARG MODULE
RUN test -n "$MODULE" || (echo "укажите --build-arg MODULE=<модуль>" && false)
WORKDIR /app
COPY --from=build /src/${MODULE}/target/${MODULE}-*.jar app.jar
# Ограничения памяти (-Xmx и др.) задаются в docker-compose через JAVA_TOOL_OPTIONS
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
