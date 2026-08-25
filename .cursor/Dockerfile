# Development environment for the AnchorPoint Flutter app.
#
# Provides the Flutter SDK and a headless Android SDK so a Cloud Agent can run
# `flutter pub get`, `flutter analyze`, `flutter test`, and build the Android
# APK. Repository-dependent work (fetching pub packages) is intentionally left
# to the environment `install` step so it tracks the checked-out source.

FROM ubuntu:24.04

# Pin the toolchain versions the project was validated against.
# Flutter 3.47.1 ships Dart 3.13.1, which satisfies the project's `sdk: ^3.10.0`.
ENV FLUTTER_VERSION=3.47.1 \
    ANDROID_SDK_ROOT=/opt/android-sdk \
    ANDROID_HOME=/opt/android-sdk \
    FLUTTER_HOME=/opt/flutter \
    DEBIAN_FRONTEND=noninteractive

# System packages: JDK 21 for Gradle, plus the utilities Flutter/Android tooling need.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        unzip \
        xz-utils \
        zip \
        openjdk-21-jdk-headless \
        libglu1-mesa \
    && rm -rf /var/lib/apt/lists/*

# Install the Flutter SDK.
RUN curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
        -o /tmp/flutter.tar.xz \
    && tar -xf /tmp/flutter.tar.xz -C /opt \
    && rm /tmp/flutter.tar.xz \
    && git config --system --add safe.directory /opt/flutter

# Install the Android command-line tools and the SDK packages the build needs.
ARG ANDROID_CMDLINE_TOOLS_VERSION=11076708
RUN mkdir -p "${ANDROID_SDK_ROOT}/cmdline-tools" \
    && curl -fsSL "https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_CMDLINE_TOOLS_VERSION}_latest.zip" \
        -o /tmp/cmdline-tools.zip \
    && unzip -q /tmp/cmdline-tools.zip -d /tmp/cmdline-tools \
    && mv /tmp/cmdline-tools/cmdline-tools "${ANDROID_SDK_ROOT}/cmdline-tools/latest" \
    && rm -rf /tmp/cmdline-tools.zip /tmp/cmdline-tools

ENV PATH="${FLUTTER_HOME}/bin:${ANDROID_SDK_ROOT}/cmdline-tools/latest/bin:${ANDROID_SDK_ROOT}/platform-tools:${PATH}"

# Accept licenses and install the platform, build-tools, platform-tools and CMake.
RUN yes | sdkmanager --licenses > /dev/null \
    && sdkmanager --install \
        "platform-tools" \
        "platforms;android-36" \
        "platforms;android-35" \
        "build-tools;36.0.0" \
        "build-tools;35.0.0" \
        "cmake;3.22.1" > /dev/null \
    && flutter config --android-sdk "${ANDROID_SDK_ROOT}" \
    && flutter config --no-analytics \
    && flutter precache --android \
    && chown -R ubuntu:ubuntu /opt/flutter /opt/android-sdk

# Cursor runs commands as the pre-existing `ubuntu` user in this base image.
USER ubuntu

# Warm the pub/Gradle caches for the ubuntu user so first-run setup is faster.
RUN git config --global --add safe.directory /opt/flutter \
    && flutter doctor -v || true
