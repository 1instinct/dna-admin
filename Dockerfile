# https://docs.docker.com/compose/rails/#define-the-project
# bullseye: the Buster apt repos are EOL; ruby:2.7-bullseye ships Ruby 2.7.8 (see .ruby-version)
FROM ruby:2.7-bullseye
# The qq is for silent output in the console
RUN apt-get update -qq && apt-get install -y \
    build-essential \
    libpq-dev \
    nodejs \
    npm \
    curl \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir /app
WORKDIR /app

COPY Gemfile /app/Gemfile
COPY Gemfile.lock /app/Gemfile.lock

RUN gem install bundler -v 2.4.22 && \
    bundle config set force_ruby_platform true && \
    bundle install

COPY . /app

# Precompile assets without a database (SECRET_KEY_BASE placeholder is build-time only;
# config/application.rb patches Spree's DB_EXCEPTIONS so the missing DB host is tolerated)
RUN RAILS_ENV=production SECRET_KEY_BASE=placeholder bundle exec rake assets:precompile

EXPOSE 3000
CMD rm -f tmp/pids/server.pid && bundle exec rails server -b 0.0.0.0
