/* Produces lz4-compressed messages to librdkafka's in-process mock cluster,
 * checks from the producer's statistics that they went out compressed, and
 * reads them back. Then round-trips a frame through @lz4's own frame API in
 * the same binary, so one program links librdkafka and the lz4 module. */

#include <lz4.h>
#include <lz4frame.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <librdkafka/rdkafka.h>
#include <librdkafka/rdkafka_mock.h>

#define MSG_CNT 1000
#define MSG_SIZE 1024
#define TOPIC "lz4_round_trip"

static int delivered = 0;
static int delivery_errors = 0;
static long long tx_bytes = -1;
static long long txmsg_bytes = -1;

static void fail(const char *what, const char *detail) {
  fprintf(stderr, "FAIL: %s%s%s\n", what, detail ? ": " : "", detail ? detail : "");
  exit(1);
}

static void payload(int i, char *buf) {
  int n = snprintf(buf, MSG_SIZE, "message %d: ", i);
  for (int j = n; j < MSG_SIZE; j++) buf[j] = (char)('a' + (j % 7));
}

static void dr_cb(rd_kafka_t *rk, const rd_kafka_message_t *m, void *opaque) {
  (void)rk;
  (void)opaque;
  if (m->err)
    delivery_errors++;
  else
    delivered++;
}

/* The top-level "tx_bytes" (bytes sent to brokers) and "txmsg_bytes" (message
 * payload bytes) appear once each in librdkafka's statistics JSON. */
static long long stat(const char *json, const char *key) {
  const char *p = strstr(json, key);
  return p ? atoll(p + strlen(key)) : -1;
}

static int stats_cb(rd_kafka_t *rk, char *json, size_t len, void *opaque) {
  (void)rk;
  (void)len;
  (void)opaque;
  tx_bytes = stat(json, "\"tx_bytes\":");
  txmsg_bytes = stat(json, "\"txmsg_bytes\":");
  return 0;
}

static void set(rd_kafka_conf_t *conf, const char *k, const char *v) {
  char err[512];
  if (rd_kafka_conf_set(conf, k, v, err, sizeof(err)) != RD_KAFKA_CONF_OK) fail(k, err);
}

static void kafka_round_trip(void) {
  char err[512], buf[MSG_SIZE];
  rd_kafka_conf_t *conf = rd_kafka_conf_new();
  set(conf, "test.mock.num.brokers", "1");
  set(conf, "compression.codec", "lz4");
  set(conf, "linger.ms", "50");
  set(conf, "statistics.interval.ms", "100");
  rd_kafka_conf_set_dr_msg_cb(conf, dr_cb);
  rd_kafka_conf_set_stats_cb(conf, stats_cb);
  rd_kafka_t *producer = rd_kafka_new(RD_KAFKA_PRODUCER, conf, err, sizeof(err));
  if (!producer) fail("producer", err);

  rd_kafka_mock_cluster_t *cluster = rd_kafka_handle_mock_cluster(producer);
  if (!cluster) fail("no mock cluster", NULL);
  if (rd_kafka_mock_topic_create(cluster, TOPIC, 1, 1)) fail("mock topic", NULL);
  const char *bootstraps = rd_kafka_mock_cluster_bootstraps(cluster);

  for (int i = 0; i < MSG_CNT; i++) {
    payload(i, buf);
    rd_kafka_resp_err_t e = rd_kafka_producev(
        producer, RD_KAFKA_V_TOPIC(TOPIC), RD_KAFKA_V_PARTITION(0),
        RD_KAFKA_V_VALUE(buf, MSG_SIZE), RD_KAFKA_V_MSGFLAGS(RD_KAFKA_MSG_F_COPY),
        RD_KAFKA_V_END);
    if (e) fail("produce", rd_kafka_err2str(e));
  }
  if (rd_kafka_flush(producer, 30000)) fail("flush timed out", NULL);
  if (delivered != MSG_CNT || delivery_errors) fail("delivery", NULL);
  /* Wait for statistics that count every message. */
  for (int i = 0; i < 50 && txmsg_bytes < (long long)MSG_CNT * MSG_SIZE; i++)
    rd_kafka_poll(producer, 100);
  printf("produced %d messages: %lld payload bytes, %lld bytes sent\n", MSG_CNT, txmsg_bytes,
         tx_bytes);
  if (txmsg_bytes < (long long)MSG_CNT * MSG_SIZE) fail("statistics never counted the messages", NULL);
  /* The payload compresses well, so lz4 sends far less than the payload. */
  if (tx_bytes <= 0 || tx_bytes * 4 > txmsg_bytes) fail("messages did not go out lz4-compressed", NULL);

  conf = rd_kafka_conf_new();
  set(conf, "bootstrap.servers", bootstraps);
  set(conf, "group.id", "lz4_round_trip");
  set(conf, "enable.auto.commit", "false");
  rd_kafka_t *consumer = rd_kafka_new(RD_KAFKA_CONSUMER, conf, err, sizeof(err));
  if (!consumer) fail("consumer", err);
  rd_kafka_topic_partition_list_t *parts = rd_kafka_topic_partition_list_new(1);
  rd_kafka_topic_partition_list_add(parts, TOPIC, 0)->offset = RD_KAFKA_OFFSET_BEGINNING;
  if (rd_kafka_assign(consumer, parts)) fail("assign", NULL);
  rd_kafka_topic_partition_list_destroy(parts);

  int received = 0;
  for (int idle = 0; received < MSG_CNT && idle < 300;) {
    rd_kafka_message_t *m = rd_kafka_consumer_poll(consumer, 100);
    if (!m) {
      idle++;
      continue;
    }
    if (m->err) fail("consume", rd_kafka_message_errstr(m));
    payload((int)m->offset, buf);
    if (m->offset != received || m->len != MSG_SIZE || memcmp(m->payload, buf, MSG_SIZE))
      fail("consumed message differs from the one produced", NULL);
    received++;
    rd_kafka_message_destroy(m);
  }
  if (received != MSG_CNT) fail("did not read every message back", NULL);
  printf("consumed %d messages, all equal to what was produced\n", received);

  rd_kafka_consumer_close(consumer);
  rd_kafka_destroy(consumer);
  rd_kafka_destroy(producer);
}

static void frame_round_trip(void) {
  static char src[100000], dst[120000], back[100000];
  for (int i = 0; i < (int)sizeof(src); i++) src[i] = (char)(i % 251 * (i % 7));
  LZ4F_preferences_t prefs;
  memset(&prefs, 0, sizeof(prefs));
  prefs.compressionLevel = 10;
  prefs.frameInfo.contentChecksumFlag = LZ4F_contentChecksumEnabled;
  size_t n = LZ4F_compressFrame(dst, sizeof(dst), src, sizeof(src), &prefs);
  if (LZ4F_isError(n)) fail("LZ4F_compressFrame", LZ4F_getErrorName(n));
  LZ4F_dctx *dctx;
  if (LZ4F_isError(LZ4F_createDecompressionContext(&dctx, LZ4F_VERSION))) fail("dctx", NULL);
  size_t out = sizeof(back), in = n;
  size_t r = LZ4F_decompress(dctx, back, &out, dst, &in, NULL);
  LZ4F_freeDecompressionContext(dctx);
  if (LZ4F_isError(r)) fail("LZ4F_decompress", LZ4F_getErrorName(r));
  if (r != 0 || out != sizeof(src) || memcmp(src, back, sizeof(src))) fail("lz4 frame differs", NULL);
  printf("lz4 frame with content checksum: %zu -> %zu bytes and back\n", sizeof(src), n);
}

int main(void) {
  printf("librdkafka %s, lz4 %s\n", rd_kafka_version_str(), LZ4_versionString());
  kafka_round_trip();
  frame_round_trip();
  printf("PASS\n");
  return 0;
}
