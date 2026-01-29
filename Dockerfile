FROM postgres:15

# Install build dependencies
RUN apt-get update && apt-get install -y \
    make \
    gcc \
    postgresql-server-dev-15 \
    && rm -rf /var/lib/apt/lists/*

# Copy project files
WORKDIR /build
COPY . .

# Build and install the extension via PGXS
RUN make && make install

# Cleanup build files
RUN rm -rf /build

# Copy test script for manual verification if needed
COPY sql/timeql_test.sql /timeql_test.sql
