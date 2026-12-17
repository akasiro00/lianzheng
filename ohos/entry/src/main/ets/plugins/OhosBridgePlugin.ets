import {
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';
import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';

const CHANNEL_NAME = 'com.lianzheng.lianzheng_archive/ohos_bridge';
const MAX_SINGLE_FILE_BYTES = 64 * 1024 * 1024;

/**
 * 鸿蒙原生能力桥接插件：
 * - getAppFilesDir: 获取应用沙箱 filesDir，用于落盘本地 archive.sqlite3
 * - pickFiles: 调起系统 DocumentViewPicker 选择单个/多个文档并直接读取字节
 * - saveFile: 调起系统 DocumentViewPicker 保存导出文件（.zip / .xlsx / .lzbak）
 */
export default class OhosBridgePlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  getUniqueClassName(): string {
    return 'OhosBridgePlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    if (this.channel != null) {
      this.channel.setMethodCallHandler(null);
      this.channel = null;
    }
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method === 'getAppFilesDir') {
      try {
        result.success(this.context.filesDir);
      } catch (err) {
        result.error('FILES_DIR_ERROR', `无法获取鸿蒙沙箱目录: ${String(err)}`, null);
      }
      return;
    }

    if (call.method === 'pickFiles') {
      this.handlePickFiles(call, result);
      return;
    }

    if (call.method === 'saveFile') {
      this.handleSaveFile(call, result);
      return;
    }

    result.notImplemented();
  }

  private async handlePickFiles(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      const allowMultiple = Boolean(call.argument('allowMultiple'));
      const rawExts = call.argument('allowedExtensions') as Array<string> | undefined;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = allowMultiple ? 500 : 1;
      if (rawExts && rawExts.length > 0) {
        const suffixes: Array<string> = [];
        for (let i = 0; i < rawExts.length; i++) {
          const ext = rawExts[i].trim();
          if (ext.length > 0) {
            suffixes.push(ext.startsWith('.') ? ext : `.${ext}`);
          }
        }
        if (suffixes.length > 0) {
          options.fileSuffixFilters = suffixes;
        }
      }

      const documentPicker = new picker.DocumentViewPicker(this.context);
      const uris: Array<string> = await documentPicker.select(options);
      if (!uris || uris.length === 0) {
        result.success([]);
        return;
      }

      const items: Array<Map<string, Object>> = [];
      for (let i = 0; i < uris.length; i++) {
        const uri = uris[i];
        const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
        try {
          const stat = fileIo.statSync(file.fd);
          if (stat.size > MAX_SINGLE_FILE_BYTES) {
            continue;
          }
          const buffer = new ArrayBuffer(stat.size);
          if (stat.size > 0) {
            fileIo.readSync(file.fd, buffer);
          }
          const item = new Map<string, Object>();
          item.set('name', this.extractFileName(uri));
          item.set('path', uri);
          item.set('bytes', new Uint8Array(buffer));
          items.push(item);
        } finally {
          fileIo.closeSync(file);
        }
      }
      result.success(items);
    } catch (err) {
      result.error('PICK_FILES_ERROR', `鸿蒙文件选择失败: ${String(err)}`, null);
    }
  }

  private async handleSaveFile(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      const fileName = String(call.argument('fileName') ?? 'export.bin');
      const bytes = call.argument('bytes') as Uint8Array | undefined;
      const rawExts = call.argument('allowedExtensions') as Array<string> | undefined;
      if (!bytes) {
        result.error('SAVE_FILE_ERROR', '待保存的数据为空', null);
        return;
      }

      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [fileName];
      if (rawExts && rawExts.length > 0) {
        const suffixes: Array<string> = [];
        for (let i = 0; i < rawExts.length; i++) {
          const ext = rawExts[i].trim();
          if (ext.length > 0) {
            suffixes.push(ext.startsWith('.') ? ext : `.${ext}`);
          }
        }
        if (suffixes.length > 0) {
          options.fileSuffixChoices = suffixes;
        }
      }

      const documentPicker = new picker.DocumentViewPicker(this.context);
      const uris: Array<string> = await documentPicker.save(options);
      if (!uris || uris.length === 0) {
        result.success(null);
        return;
      }

      const targetUri = uris[0];
      const file = fileIo.openSync(
        targetUri,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC | fileIo.OpenMode.CREATE
      );
      try {
        const copyBuf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
        fileIo.writeSync(file.fd, copyBuf);
      } finally {
        fileIo.closeSync(file);
      }
      result.success(targetUri);
    } catch (err) {
      result.error('SAVE_FILE_ERROR', `鸿蒙文件保存失败: ${String(err)}`, null);
    }
  }

  private extractFileName(uri: string): string {
    const slashIdx = uri.lastIndexOf('/');
    const raw = slashIdx >= 0 ? uri.substring(slashIdx + 1) : uri;
    try {
      return decodeURIComponent(raw);
    } catch (_err) {
      return raw;
    }
  }
}
