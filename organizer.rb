require "fileutils"
require "json"
require "time"

if ARGV.include?("--help")
  puts <<~HELP
    RubyNest - File Organizer

    Usage: ruby organizer.rb <folder>

    Options:
      --dry-run   Preview without moving files
      --help      Show this help message
  HELP

  exit 0
end


folder = ARGV.find { |arg| arg != "--dry-run" }
dry_run = ARGV.include?("--dry-run")

allowed_options = ["--dry-run"]

unknown_options = ARGV.select do |arg|
  arg.start_with?("--") && !allowed_options.include?(arg)
end

unless unknown_options.empty?
  puts "Unknown option: #{unknown_options.join(',')}"
  exit 1
end

folder_args = ARGV.reject { |arg| arg == "--dry-run"}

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

history_file = File.join(folder, ".ruby_history.json")

history = if File.exist?(history_file)
  JSON.parse(File.read(history_file))
else
  []
end

new_moves = []

files = Dir.entries(folder)

puts "Scanning folder: #{File.expand_path(folder)}"
puts "Found entries: #{files.inspect}"

categories = ["Images", "Documents", "Videos", "Archives", "Others"]

unless dry_run
  categories.each do |category|
    category_path = File.join(folder, category)
    Dir.mkdir(category_path) unless Dir.exist?(category_path)
  end
end

files.each do |file|
  next if file == ".ruby_history.json"

  file_path = File.join(folder, file)

  if File.file?(file_path)
    extension = File.extname(file).downcase

    if [".jpg", ".png", ".gif"].include?(extension)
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
    destination = File.join(destination_folder, file)

    if File.exist?(destination)
      puts "SKIPPED: #{file} already exists in #{category}"
      next
    end

    puts "#{file} -> #{category}"

    unless dry_run
      FileUtils.mv(file_path, destination)

      new_moves << {
        source: File.expand_path(file_path),
        destination: File.expand_path(destination),
        moved_at: Time.now.utc.iso8601
      }
    end
  end
end

unless dry_run || new_moves.empty?
  history.concat(new_moves)

  File.write(
    history_file,
    JSON.pretty_generate(history)
  )

  puts "History saved: #{history_file}"
end