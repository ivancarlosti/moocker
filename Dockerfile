# PHP version used for the base image. Override at build time when needed:
#   docker build --build-arg PHP_VERSION=8.4 -t moocker .
ARG PHP_VERSION=8.5.13
FROM php:${PHP_VERSION}-apache

# Install required packages and PHP extensions
RUN apt-get update && apt-get install -y \
    libzip-dev \
    libpng-dev \
    libicu-dev \
    libxml2-dev \
    libfreetype6-dev \
    libjpeg62-turbo-dev \
    git \
    unzip \
    cron \
    && docker-php-ext-configure gd --with-freetype --with-jpeg \
    && docker-php-ext-install -j$(nproc) mysqli zip gd intl soap exif \
    && if ! php -m | grep -qi 'Zend OPcache'; then docker-php-ext-install -j$(nproc) opcache; fi \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# Install composer
COPY --from=composer:2.11.4 /usr/bin/composer /usr/bin/composer

# Set recommended OPcode cache for Moodle
RUN { \
    echo 'opcache.memory_consumption=128'; \
    echo 'opcache.interned_strings_buffer=8'; \
    echo 'opcache.max_accelerated_files=4000'; \
    echo 'opcache.revalidate_freq=60'; \
    echo 'opcache.enable_cli=1'; \
} > /usr/local/etc/php/conf.d/opcache-recommended.ini

# Enable Apache mod_rewrite
RUN a2enmod rewrite

# Increase PHP limits for Moodle
RUN { \
    echo 'max_execution_time = 300'; \
    echo 'memory_limit = 512M'; \
    echo 'post_max_size = 50M'; \
    echo 'upload_max_filesize = 50M'; \
    echo 'max_input_vars = 5000'; \
    echo 'zend.exception_ignore_args = On'; \
} > /usr/local/etc/php/conf.d/moodle-php.ini

# Allow fetching a specific Moodle branch or tag dynamically
ARG MOODLE_VERSION=v5.3.2
ENV MOODLE_VERSION=${MOODLE_VERSION}

# Clone Moodle source code
WORKDIR /var/www/html
RUN rm -rf * \
    && git clone --depth=1 --branch ${MOODLE_VERSION} https://github.com/moodle/moodle.git . \
    && chown -R www-data:www-data /var/www/html \
    && chmod -R 755 /var/www/html \
    && git config --global --add safe.directory /var/www/html \
    && composer install --no-dev --classmap-authoritative --no-interaction

# Create moodledata directory
RUN mkdir -p /var/www/moodledata \
    && chown -R www-data:www-data /var/www/moodledata \
    && chmod -R 777 /var/www/moodledata

# Copy entrypoint script for auto-configuration
COPY moodle-entrypoint.sh /usr/local/bin/moodle-entrypoint.sh
RUN chmod +x /usr/local/bin/moodle-entrypoint.sh

# Copy cron log rotation helper (keeps /var/www/moodledata/cron.log bounded)
COPY moodle-cron-logrotate.sh /usr/local/bin/moodle-cron-logrotate.sh
RUN chmod +x /usr/local/bin/moodle-cron-logrotate.sh

# Moodle cron job — runs every minute to process background tasks (email, backups, etc.)
# The log is size-checked hourly and force-rotated once a day so it can never fill
# the mounted moodledata volume. /etc/cron.d is the single source of truth: the job
# must NOT also be installed into www-data's user crontab, because that file has no
# user column and only produced "/bin/sh: www-data: not found" noise in cron.log.
RUN printf '%s\n' \
      '* * * * * www-data /usr/local/bin/php /var/www/html/admin/cli/cron.php >> /var/www/moodledata/cron.log 2>&1' \
      '7 * * * * www-data /usr/local/bin/moodle-cron-logrotate.sh' \
      '15 3 * * * www-data /usr/local/bin/moodle-cron-logrotate.sh --force' \
    > /etc/cron.d/moodle \
    && chmod 0644 /etc/cron.d/moodle

# Update Apache configuration to point to Moodle public directory
# Moodle 5.0+ requires DocumentRoot to be /var/www/html/public
ENV APACHE_DOCUMENT_ROOT=/var/www/html/public
RUN sed -ri -e 's!/var/www/html!${APACHE_DOCUMENT_ROOT}!g' /etc/apache2/sites-available/*.conf \
    && sed -ri -e 's!/var/www/!${APACHE_DOCUMENT_ROOT}/!g' /etc/apache2/apache2.conf /etc/apache2/conf-available/*.conf \
    && echo "ServerName localhost" >> /etc/apache2/apache2.conf

# Moodle 5.x serves its ESM/React assets through the router in public/r.php.
# Without a fallback, paths such as /core/esm/... return 404 and JS blocks never
# finish loading (the dashboard stays on skeleton placeholders).
RUN printf '<Directory %s>\n    FallbackResource /r.php\n</Directory>\n' "$APACHE_DOCUMENT_ROOT" \
    > /etc/apache2/conf-available/moodle-router.conf \
    && a2enconf moodle-router

EXPOSE 80

ENTRYPOINT ["/usr/local/bin/moodle-entrypoint.sh"]
