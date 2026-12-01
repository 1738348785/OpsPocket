#ifndef OPSPOCKET_LOCAL_TOOLS_NATIVE_H
#define OPSPOCKET_LOCAL_TOOLS_NATIVE_H

#include "napi/native_api.h"

namespace opspocket_local {

napi_value NapiLocalSysInfo(napi_env env, napi_callback_info info);
napi_value NapiLocalNetworkInterfaces(napi_env env, napi_callback_info info);
napi_value NapiLocalDnsResolve(napi_env env, napi_callback_info info);
napi_value NapiLocalPingOnce(napi_env env, napi_callback_info info);
napi_value NapiLocalScanPorts(napi_env env, napi_callback_info info);
napi_value NapiLocalInspectX509Cert(napi_env env, napi_callback_info info);

} // namespace opspocket_local

#endif // OPSPOCKET_LOCAL_TOOLS_NATIVE_H
