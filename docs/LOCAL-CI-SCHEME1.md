# 本地CI 方案一：编译器做成 App 内置库

Mike 拍板：iOS 不能运行任意二进制是最大问题，采用方案一——Swift/LLVM
编译器与 lld 链接器做成 App 内置库/框架，进程内调用编译与链接，
提取的 iPhoneOS.sdk 提供头文件与系统库，不 exec 外部二进制。

## 已核实的先例与协议

- Appwright（blackpaw-studio/appwright，AGPL-3.0，与 PocketCommit
  协议一致）：iPhone 上用真实 Swift 编译器本机编译 SwiftUI 应用，
  可导出 IPA；工具链由 Swift 与 LLVM 源码为 iOS 编译，
  `scripts/fetch-deps.sh` 可下载预构建编译器，改编译器本身需
  CMake/Ninja 与约 60 GB 磁盘。IPA 约 60 MB。SDK 约 309 MB，
  由用户用自己的 Apple ID 从 Apple 下载，App 不分发 Apple SDK。
- LLVM/lld：Apache-2.0 WITH LLVM-exception，可商用；lld 支持
  作为库使用（lld::macho::link 进程内入口），Mach-O arm64 链接。
- Swift 编译器官方构建系统默认只为 iOS 构建运行时库，不构建
  编译器本身；为 iOS 构建 libswiftFrontend 等库需要补目标与补丁，
  Appwright 已验证这条路可走通。

## 集成路线

1. 借鉴 Appwright 的预构建编译器获取方式与补丁（AGPL-3.0，
   保留出处与协议声明），把编译器/链接器以 framework 形式
   随 PocketCommit 签名打包，体积预算约 +50 MB。
2. 最小原型：进程内调用编译器库，用提取 SDK 编译一个简单
   Swift 文件产出 arm64 目标文件，再用 lld 库链接，产物可验证；
   记录体积、内存峰值、Swift 版本与 SDK 匹配关系。
3. 原型通过后集成进本地CI：阶段为提取检查、编译、链接、
   签名、打包 IPA，日志仿 Actions，失败给真实阶段与报错。
4. 可行子集先覆盖无 Build Script、无宏/插件、少依赖的
   简单 SwiftUI 单 target 工程；超出子集在界面明说不支持哪一步。

## 未验证

- 预构建编译器与 PocketCommit 工程（XcodeGen、iOS 26+）的
  链接兼容性、签名与侧载安装后的运行状态。
- iPhone 13 上编译内存峰值与耗时。
- 真 Apple ID 登录、自动证书与真本地构建出 IPA 的全流程。
