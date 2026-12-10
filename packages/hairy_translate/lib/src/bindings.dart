import 'dart:ffi';

import 'package:ffi/ffi.dart';

typedef BtService = Pointer<Void>;
typedef BtModel = Pointer<Void>;
typedef BtLid = Pointer<Void>;

@Native<Pointer<Utf8> Function()>(symbol: 'bt_version')
external Pointer<Utf8> btVersion();

@Native<Int32 Function(Size, Pointer<BtService>, Pointer<Pointer<Utf8>>)>(
  symbol: 'bt_service_create',
)
external int btServiceCreate(
  int cacheSize,
  Pointer<BtService> out,
  Pointer<Pointer<Utf8>> error,
);

@Native<Void Function(BtService)>(symbol: 'bt_service_free')
external void btServiceFree(BtService service);

@Native<
  Int32 Function(
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<BtModel>,
    Pointer<Pointer<Utf8>>,
  )
>(symbol: 'bt_model_load')
external int btModelLoad(
  Pointer<Utf8> configYaml,
  Pointer<Utf8> modelDir,
  Pointer<BtModel> out,
  Pointer<Pointer<Utf8>> error,
);

@Native<Void Function(BtModel)>(symbol: 'bt_model_free')
external void btModelFree(BtModel model);

@Native<
  Int32 Function(
    BtService,
    BtModel,
    BtModel,
    Pointer<Pointer<Utf8>>,
    Size,
    Uint32,
    Pointer<Pointer<Pointer<Utf8>>>,
    Pointer<Pointer<Utf8>>,
  )
>(symbol: 'bt_translate')
external int btTranslate(
  BtService service,
  BtModel model,
  BtModel pivot,
  Pointer<Pointer<Utf8>> texts,
  int count,
  int flags,
  Pointer<Pointer<Pointer<Utf8>>> out,
  Pointer<Pointer<Utf8>> error,
);

@Native<Void Function(Pointer<Pointer<Utf8>>, Size)>(symbol: 'bt_free_strings')
external void btFreeStrings(Pointer<Pointer<Utf8>> strings, int count);

@Native<Void Function(Pointer<Utf8>)>(symbol: 'bt_free_string')
external void btFreeString(Pointer<Utf8> string);

@Native<Int32 Function(Pointer<Utf8>, Pointer<BtLid>, Pointer<Pointer<Utf8>>)>(
  symbol: 'bt_lid_load',
)
external int btLidLoad(
  Pointer<Utf8> path,
  Pointer<BtLid> out,
  Pointer<Pointer<Utf8>> error,
);

@Native<Void Function(BtLid)>(symbol: 'bt_lid_free')
external void btLidFree(BtLid lid);

@Native<
  Int32 Function(
    BtLid,
    Pointer<Utf8>,
    Int32,
    Pointer<Pointer<Utf8>>,
    Pointer<Pointer<Utf8>>,
  )
>(symbol: 'bt_lid_detect')
external int btLidDetect(
  BtLid lid,
  Pointer<Utf8> text,
  int k,
  Pointer<Pointer<Utf8>> out,
  Pointer<Pointer<Utf8>> error,
);
