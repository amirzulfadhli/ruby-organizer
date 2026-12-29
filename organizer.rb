require "fileutils"
require "json"
require "time"
require "securerandom"
require "find"

if ARGV.include?("--help")
  puts <<~HELP
    RubyNest - File Organizer

    Usage: ruby organizer.rb <folder>

    Options:
      --dry-run   Preview without moving files
      --recursive Include files from subfolders
      --help      Show this help message
  HELP

  exit 0
end

allowed_options = ["--dry-run", "--recursive"]

folder = ARGV.find { |arg| !allowed_options.include?(arg) }
dry_run = ARGV.include?("--dry-run")
recursive = ARGV.include?("--recursive")

unknown_options = ARGV.select do |arg|
  arg.start_with?("--") && !allowed_options.include?(arg)
end

unless unknown_options.empty?
  puts "Unknown option: #{unknown_options.join(',')}"
  exit 1
end

folder_args = ARGV.reject { |arg| allowed_options.include?(arg)}

if folder_args.length > 1
  puts "Error: Expected exactly one folder"
  exit 1
end

if folder.nil?
  puts "Usage: ruby organizer.rb <folder>"
  exit 1
end

unless Dir.exist?(folder)
  puts "Error: Folder '#{folder}' does not exist"
  exit 1
end

config_file = File.join(folder, ".ruby_categories.json")

begin
  custom_categories = if File.file?(config_file)
    JSON.parse(File.read(config_file))
  else
    {}
  end
rescue JSON::ParserError
  puts "Invalid category configuration"
  exit 1
end

unless custom_categories.is_a?(Hash)
  puts "Invalid category structure"
  exit 1
end

valid_extensions = custom_categories.values.all? do |extensions|
  extensions.is_a?(Array) && extensions.all? { |ext| ext.is_a?(String)}
end

unless valid_extensions
  puts "Invalid category extensions"
  exit 1
end

valid_names = custom_categories.keys.all? do |name|
  name.is_a?(String) &&
    !name.strip.empty? &&
    name !~ /[<>:"\/\\|?*\x00-\x1F]/ &&
    !name.end_with?("."," ") &&
    ![".", ".."].include?(name) &&
    !name.match?(/\A(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?\z/i)
end

unless valid_names
  puts "Invalid category name"
  exit 1
end

valid_formats = custom_categories.values.flatten.all? do |ext|
  ext.match?(/\A\.[a-zA-z0-9]+\z/)
end

unless valid_formats
  puts "Invalid extension format"
  exit 1
end

all_extensions = custom_categories.values.flatten.map(&:downcase)

if all_extensions.uniq.length != all_extensions.length
  puts "Duplicate category extension"
  exit 1
end

history_file = File.join(folder, ".ruby_history.json")

begin
    history = if File.exist?(history_file)
    JSON.parse(File.read(history_file))
  else
    []
  end
rescue JSON::ParserError
  puts "Invalid history file"
  exit 1
end

unless history.is_a?(Array)
  puts "Invalid history structure"
  exit 1
end

valid_entries = history.all? do |entry|
  entry.is_a?(Hash) &&
    entry["source"].is_a?(String) &&
    !entry["source"].strip.empty? &&
    entry["destination"].is_a?(String) &&
    !entry["destination"].strip.empty?
end

unless valid_entries
  puts "Invalid history entries"
  exit 1
end

new_moves = []
had_error = false

default_categories = ["Images", "Documents", "Videos", "Archives", "Others"]

categories = default_categories + custom_categories.keys

unsafe_category = categories.find do |category|
  category_path = File.join(folder, category)
  File.symlink?(category_path)
end

if unsafe_category
  puts "Unsafe category folder: #{unsafe_category}"
  exit 1
end

files = if recursive
  root = File.expand_path(folder)
  found = []

  Find.find(root) do |path|
    next if path == root

    if File.symlink?(path)
      Find.prune
    elsif File.directory?(path)
      directory_name = File.basename(path)

      category_at_root = File.dirname(path) == root &&
        categories.any? { |name| name.casecmp?(directory_name) }

      protected_directories = [".git", ".svn", ".hg"]

      if protected_directories.include?(directory_name) || category_at_root
        Find.prune
      end
    elsif File.file?(path)
      found << path.delete_prefix("#{root}#{File::SEPARATOR}")
    end
  end

  found
else
  Dir.entries(folder)
end

puts "Scanning: #{File.expand_path(folder)}"
puts "Found entries: #{files.inspect}"

normalized_names = categories.map(&:downcase)

if normalized_names.uniq.length != normalized_names.length
  puts "Duplicate category name"
  exit 1
end

unsafe_category = categories.find do |category|
  category_path = File.join(folder, category)
  File.symlink?(category_path)
end

if unsafe_category
  puts "Unsafe category folder: #{unsafe_category}"
  exit 1
end

unless dry_run
  categories.each do |category|
    category_path = File.join(folder, category)
    Dir.mkdir(category_path) unless Dir.exist?(category_path)
  end
end

files.each do |file|
  next if file == ".ruby_history.json"
  next if file == ".ruby_categories.json"

  file_path = File.join(folder, file)

  if File.file?(file_path)
    extension = File.extname(file).downcase

    custom_category = custom_categories.find do |name, extensions|
      extensions.any? { |ext| ext.downcase == extension}
    end

    if custom_category
      category = custom_category[0]
    elsif [".jpg", ".png", ".gif"].include?(extension)
      category = "Images"
    elsif [".pdf", ".txt", ".docx"].include?(extension)
      category = "Documents"
    elsif [".mp4", ".mkv", ".mov"].include?(extension)
      category = "Videos"
    elsif [".zip", ".rar", ".7z"].include?(extension)
      category = "Archives"
    else
      category = "Others"
    end

    destination_folder = File.join(folder, category)
    destination = File.join(destination_folder, File.basename(file))

    if File.exist?(destination)
      puts "SKIPPED: #{file} already exists in #{category}"
      next
    end

    puts "#{file} -> #{category}"

    unless dry_run
      # FileUtils.mv(file_path, destination)

      # new_moves << {
      #   source: File.expand_path(file_path),
      #   destination: File.expand_path(destination),
      #   moved_at: Time.now.utc.iso8601
      # }
      begin
        FileUtils.mv(file_path, destination)

        new_moves << {
          source: File.expand_path(file_path),
          destination: File.expand_path(destination),
          moved_at: Time.now.utc.iso8601
        }
      rescue IOError, SystemCallError => e
        had_error = true
        warn "FAILED: #{file}: #{e.message}" 
      end
    end
  end
end

unless dry_run || new_moves.empty?
  history.concat(new_moves)

  temp_history = "#{history_file}.tmp-#{SecureRandom.hex(8)}"

  begin
    File.write(temp_history, JSON.pretty_generate(history))
    File.rename(temp_history, history_file)
  rescue IOError, SystemCallError => e
    warn "History save failed #{e.message}"

    new_moves.reverse_each do |move|
      source = move[:source]
      destination = move[:destination]

      begin
        if File.exist?(source) || File.symlink?(source) || !File.exist?(destination) || File.symlink?(destination)
          warn "ROLLBACK SKIPPED: #{destination}"
          warn "MANUAL RECOVERY REQUIRED: #{destination} could not be rrestored to #{source}"
          next
        end

        File.link(destination,source)
        File.unlink(destination)

        puts "ROLLED BACK: #{source}"

      rescue SystemCallError => rollback_error
        warn "ROLLBACK FAILED: #{source}: #{rollback_error.message}"
        warn "MANUAL RECOVERY REQUIRED: Move #{destination} back to #{source} after checking both paths"
      end
    end

    exit 1

  ensure
    File.delete(temp_history) if File.exist?(temp_history)
  end


  puts "History saved: #{history_file}"
end

exit 1 if had_error