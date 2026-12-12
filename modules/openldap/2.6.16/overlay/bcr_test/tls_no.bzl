"""A cc_test that builds itself and its deps with @openldap//:tls set to no."""

load("@rules_cc//cc:cc_test.bzl", "cc_test")
load("@with_cfg.bzl", "with_cfg")

cc_test_tls_no, _cc_test_tls_no_internal = with_cfg(cc_test).set(Label("@openldap//:tls"), "no").build()
