/*
 * TOPG RKP Zygisk component.
 *
 * Adapted from the RKP matching module by Najip (GPL-3.0); licensing review pending.
 * It is a separate Zygisk module, independent from the TOPG spoofing library and from the
 * TOPG scope. Only the applications listed in rkp_targets.txt are modified: their Java Build
 * manufacturer fields are set to the keybox value. Every other process is left untouched.
 * The library is unloaded right after postAppSpecialize, so nothing stays mapped.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/system_properties.h>
#include <sys/types.h>
#include <unistd.h>

#include "zygisk.hpp"

namespace {

constexpr const char *kEnabledPath = "/data/adb/COPG-VD/tee/rkp_spoof.prop";
constexpr const char *kValuePath = "/data/adb/COPG-VD/tee/rkp.topg";
constexpr const char *kTargetsPath = "/data/adb/COPG-VD/tee/rkp_targets.txt";

struct CompanionReply {
    uint8_t apply;
    char value[PROP_VALUE_MAX];
};

bool read_exact(int fd, void *buf, size_t len) {
    auto *p = static_cast<uint8_t *>(buf);
    while (len > 0) {
        ssize_t n = read(fd, p, len);
        if (n <= 0) return false;
        p += n;
        len -= static_cast<size_t>(n);
    }
    return true;
}

bool write_exact(int fd, const void *buf, size_t len) {
    const auto *p = static_cast<const uint8_t *>(buf);
    while (len > 0) {
        ssize_t n = write(fd, p, len);
        if (n <= 0) return false;
        p += n;
        len -= static_cast<size_t>(n);
    }
    return true;
}

void trim_line(char *s) {
    size_t len = strlen(s);
    while (len > 0 && (s[len - 1] == '\n' || s[len - 1] == '\r' || s[len - 1] == ' ' || s[len - 1] == '\t')) {
        s[--len] = '\0';
    }
}

bool pkg_matches(const char *proc_name, const char *pattern) {
    size_t plen = strlen(pattern);
    if (plen == 0) return false;
    if (strncmp(proc_name, pattern, plen) != 0) return false;
    char next = proc_name[plen];
    return next == '\0' || next == ':';
}

bool file_has_package(const char *path, const char *proc_name) {
    FILE *fp = fopen(path, "r");
    if (!fp) return false;
    char line[256];
    while (fgets(line, sizeof(line), fp)) {
        trim_line(line);
        if (line[0] == '\0' || line[0] == '#') continue;
        if (pkg_matches(proc_name, line)) {
            fclose(fp);
            return true;
        }
    }
    fclose(fp);
    return false;
}

bool read_single_line(const char *path, char *out, size_t out_sz) {
    FILE *fp = fopen(path, "r");
    if (!fp) return false;
    bool ok = false;
    if (fgets(out, static_cast<int>(out_sz), fp)) {
        trim_line(out);
        ok = (out[0] != '\0');
    }
    fclose(fp);
    return ok;
}

void companion_handler(int fd) {
    CompanionReply reply{};
    uint32_t name_len = 0;
    if (!read_exact(fd, &name_len, sizeof(name_len)) || name_len == 0 || name_len >= 256) {
        write_exact(fd, &reply, sizeof(reply));
        return;
    }

    char proc_name[256] = {0};
    if (!read_exact(fd, proc_name, name_len)) return;
    proc_name[name_len] = '\0';

    char flag[16] = {0};
    char keybox_value[PROP_VALUE_MAX] = {0};
    const bool enabled = read_single_line(kEnabledPath, flag, sizeof(flag)) && strcmp(flag, "1") == 0;

    if (enabled && file_has_package(kTargetsPath, proc_name) &&
        read_single_line(kValuePath, keybox_value, sizeof(keybox_value))) {
        reply.apply = 1;
        strncpy(reply.value, keybox_value, sizeof(reply.value) - 1);
    }

    write_exact(fd, &reply, sizeof(reply));
}

void set_build_field(JNIEnv *env, jclass build_cls, const char *field_name, const char *val) {
    jfieldID fid = env->GetStaticFieldID(build_cls, field_name, "Ljava/lang/String;");
    if (env->ExceptionCheck()) {
        env->ExceptionClear();
        return;
    }
    if (!fid) return;
    jstring jval = env->NewStringUTF(val);
    if (!jval) {
        if (env->ExceptionCheck()) env->ExceptionClear();
        return;
    }
    env->SetStaticObjectField(build_cls, fid, jval);
    if (env->ExceptionCheck()) env->ExceptionClear();
    env->DeleteLocalRef(jval);
}

class RkpModule : public zygisk::ModuleBase {
public:
    void onLoad(zygisk::Api *api, JNIEnv *env) override {
        api_ = api;
        env_ = env;
    }

    void preServerSpecialize(zygisk::ServerSpecializeArgs *) override {
        api_->setOption(zygisk::Option::DLCLOSE_MODULE_LIBRARY);
    }

    void preAppSpecialize(zygisk::AppSpecializeArgs *args) override {
        // The library is always unloaded once the specialization is done; postAppSpecialize
        // still runs first.
        api_->setOption(zygisk::Option::DLCLOSE_MODULE_LIBRARY);
        if (!args || !args->nice_name) return;

        const char *raw_name = env_->GetStringUTFChars(args->nice_name, nullptr);
        if (!raw_name) return;
        char proc_name[256] = {0};
        strncpy(proc_name, raw_name, sizeof(proc_name) - 1);
        env_->ReleaseStringUTFChars(args->nice_name, raw_name);

        int fd = api_->connectCompanion();
        if (fd < 0) return;

        uint32_t len = static_cast<uint32_t>(strlen(proc_name));
        CompanionReply reply{};
        bool ok = write_exact(fd, &len, sizeof(len)) &&
                  write_exact(fd, proc_name, len) &&
                  read_exact(fd, &reply, sizeof(reply));
        close(fd);

        if (!ok || reply.apply == 0 || reply.value[0] == '\0') return;
        reply.value[sizeof(reply.value) - 1] = '\0';
        strncpy(value_, reply.value, sizeof(value_) - 1);
        apply_ = true;
    }

    void postAppSpecialize(const zygisk::AppSpecializeArgs *) override {
        if (!apply_ || value_[0] == '\0') return;

        jclass build_cls = env_->FindClass("android/os/Build");
        if (env_->ExceptionCheck() || !build_cls) {
            env_->ExceptionClear();
            return;
        }

        set_build_field(env_, build_cls, "MANUFACTURER", value_);
        set_build_field(env_, build_cls, "MANUFACTURER_FOR_ATTESTATION", value_);
        env_->DeleteLocalRef(build_cls);
    }

private:
    zygisk::Api *api_ = nullptr;
    JNIEnv *env_ = nullptr;
    bool apply_ = false;
    char value_[PROP_VALUE_MAX] = {0};
};

} // namespace

REGISTER_ZYGISK_MODULE(RkpModule)
REGISTER_ZYGISK_COMPANION(companion_handler)
