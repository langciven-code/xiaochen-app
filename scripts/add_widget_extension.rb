require 'xcodeproj'

# 同样是脚本化新建 Target(见 add_share_extension.rb 的注释),这次加一个WidgetKit小组件扩展。
# 幂等:已经加过就跳过。

project_path = File.join(__dir__, '..', 'ios', 'App', 'App.xcodeproj')
project = Xcodeproj::Project.open(project_path)

EXT_NAME = 'XiaochenWidget'
BUNDLE_ID = 'com.langchen.xiaochen.XiaochenWidget'

if project.targets.any? { |t| t.name == EXT_NAME }
  puts "#{EXT_NAME} target already exists, skipping"
else
  main_target = project.targets.find { |t| t.name == 'App' }
  raise "main 'App' target not found" unless main_target

  # 17.0起才有containerBackground这个API,widget这边单独把最低系统版本提到17
  ext_target = project.new_target(:app_extension, EXT_NAME, :ios, '17.0')

  ext_target.build_configurations.each do |config|
    config.build_settings['PRODUCT_NAME'] = '$(TARGET_NAME)'
    config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = BUNDLE_ID
    config.build_settings['SWIFT_VERSION'] = '5.0'
    config.build_settings['GENERATE_INFOPLIST_FILE'] = 'NO'
    config.build_settings['INFOPLIST_FILE'] = "#{EXT_NAME}/Info.plist"
    config.build_settings['CODE_SIGN_STYLE'] = 'Automatic'
    config.build_settings['TARGETED_DEVICE_FAMILY'] = '1,2'
    config.build_settings['SKIP_INSTALL'] = 'YES'
    config.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'
    config.build_settings['CODE_SIGNING_REQUIRED'] = 'NO'
    config.build_settings['CODE_SIGN_IDENTITY'] = ''
  end

  group = project.main_group.new_group(EXT_NAME, EXT_NAME)
  swift_ref = group.new_file('XiaochenWidget.swift')
  group.new_file('Info.plist')
  ext_target.add_file_references([swift_ref])

  ['WidgetKit.framework', 'SwiftUI.framework', 'AppIntents.framework'].each do |fw|
    ref = project.frameworks_group.new_reference("System/Library/Frameworks/#{fw}")
    ref.source_tree = 'SDKROOT'
    ext_target.frameworks_build_phase.add_file_reference(ref)
  end

  main_target.add_dependency(ext_target)

  embed_phase = main_target.copy_files_build_phases.find { |p| p.symbol_dst_subfolder_spec == :plug_ins }
  unless embed_phase
    embed_phase = main_target.new_copy_files_build_phase('Embed Foundation Extensions')
    embed_phase.symbol_dst_subfolder_spec = :plug_ins
  end
  build_file = embed_phase.add_file_reference(ext_target.product_reference)
  build_file.settings = { 'ATTRIBUTES' => ['RemoveHeaderOnCopy'] }

  project.save
  puts "Added #{EXT_NAME} target (#{BUNDLE_ID})"
end
