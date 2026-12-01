# MVP image: newest official Logstash + this plugin built from the local tree.
# Verify with:
#   docker build -t logstash-s3snssqs:mvp .
#   docker run --rm logstash-s3snssqs:mvp
ARG LOGSTASH_VERSION=9.5.7
FROM docker.elastic.co/logstash/logstash:${LOGSTASH_VERSION}

USER root
WORKDIR /tmp/plugin

# Official Logstash images ship JDK + JRuby under /usr/share/logstash; `gem` is
# a jruby wrapper that needs both on PATH for Dockerfile RUN layers.
ENV JAVA_HOME=/usr/share/logstash/jdk \
    PATH="/usr/share/logstash/jdk/bin:/usr/share/logstash/vendor/jruby/bin:/usr/share/logstash/bin:${PATH}"

# Copy plugin sources and build the gem inside the Logstash (JRuby) image.
COPY . /tmp/plugin
RUN gem build logstash-input-s3-sns-sqs.gemspec \
 && logstash-plugin install --local /tmp/plugin/logstash-input-s3-sns-sqs-*.gem \
 && rm -rf /tmp/plugin

COPY docker/pipeline/mvp.conf /usr/share/logstash/pipeline/logstash.conf

USER logstash
WORKDIR /usr/share/logstash

# Default CMD: config syntax / plugin-load check (no live AWS needed).
CMD ["bin/logstash", "-f", "pipeline/logstash.conf", "--config.test_and_exit"]
