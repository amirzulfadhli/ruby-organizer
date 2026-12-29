require "json"
require "fileutils"
require "securerandom"

if ARGV.include?("--help")
  puts <<~HELP
    RubyNest  - Undo File Organization

    Usage: ruby organizer.rb <folder> [options]

    Options:
      --apply     Restore files
      --help      Show this help message
  HELP

  exit 0
end

folder = ARGV.find { |arg| !["--dry-run", "--apply"].include?(arg)}
dry_run = ARGV.include?("--dry-run")
apply = ARGV.include?("--apply")

if folder.nil? || !Dir.exist?(folder)
  warn "usage: ruby undo.rb <folder>"
  exit 1
end

history_file = File.join(folder, ".ruby_history.json")

unless File.exist?(history_file)
  warn "No history file found"
  exit 1
end

begin
  history = JSON.parse(File.read(history_file))
rescue JSON::ParserError
  warn "History file is invalid"
  exit 1
end

unless history.is_a?(Array)
  warn "Invalid history format"
  exit 1
end

valid_history = history.all? do |entry|
  entry.is_a?(Hash) &&
    entry["source"].is_a?(String) &&
    !entry["source"].strip.empty? &&
    entry["destination"].is_a?(String) &&
    !entry["destination"].strip.empty?
end

unless valid_history
  warn "History contains invalid entries"
  exit 1
end

root = File.expand_path(folder)
prefix = root + File::SEPARATOR
seen = {}

had_error = false
completed_entries = []

history.reverse_each do |entry|
  unless entry.is_a?(Hash) &&
      entry["source"].is_a?(String) &&
      entry["destination"].is_a?(String)
    puts "SKIPPED: Invalid history entry"
    next
  end

  source = File.expand_path(entry["source"])
  destination = File.expand_path(entry["destination"])

  if source == destination
    puts "SKIPPED: Source and destination are identical"
    next
  end

  if File.basename(source) == ".ruby_history.json" ||
     File.basename(destination) == ".ruby_history.json"
    puts "SKIPPED: Ruby history file"
    next
  end

  if seen[source] || seen[destination]
    puts "SKIPPED: Duplicate history path"
    next
  end

  seen[source] = true
  seen[destination] = true

  unless source.start_with?(prefix) &&
        destination.start_with?(prefix)
    puts "SKIPPED: Path outside selected folder"
    next
  end

  unless File.exist?(destination)
    puts "SKIPPED: Destination missing: #{destination}"
    next
  end

  if !apply && (File.exist?(source) ||  File.symlink?(source))
    puts "SKIPPED: Original location occupied: #{source}"
    next
  end

  if apply
    parent = File.dirname(source)

    unless Dir.exist?(parent)
      puts "SKIPPED: Original parent directory missing"
      next
    end

    begin
      resolved_root = File.realpath(root)
      resolved_parent = File.realpath(parent)
      resolved_destination = File.realpath(destination)
    rescue SystemCallError => e
      puts "SKIPPED: Cannot resolve file path #{e.message}"
      next
    end


    safe_parent = resolved_parent == resolved_root ||
      resolved_parent.start_with?(resolved_root + File::SEPARATOR)

    safe_destination = resolved_destination.start_with?(
      resolved_root  + File::SEPARATOR
    )

    unless safe_parent && safe_destination
      puts "SKIPPED: Unsafe file path"
      next
    end

    if File.exist?(source) ||  File.symlink?(source)
      if File.file?(source) &&
         File.file?(destination) &&
         !File.symlink?(source) &&
         !File.symlink?(destination) &&
         File.identical?(source, destination)

        begin
          File.unlink(destination)
          completed_entries << entry
          puts "RECOVERED: Incomplete restoration: #{source}"
        rescue SystemCallError => e
          had_error = true
          puts "FAILED: Could not complete recovery: #{source}"
          warn "Reason: #{e.message}"
        end
      else
        puts "SKIPPED: Original location occupied: #{source}"
      end

      next
    end

    if File.symlink?(source) || File.symlink?(destination) || !File.file?(destination)
      puts "SKIPPED: Unsupported file path"
      next
    end

  begin
    File.link(destination, source)

    begin
      File.unlink(destination)
      completed_entries << entry
      puts "RESTORED: #{source}"
    rescue SystemCallError => e
      had_error = true
      puts "PARTIAL: Restore incomplete #{source}"
      warn "Reason: #{e.message}"
    end
  rescue SystemCallError => e
    had_error = true
    puts "FAILED: Could not restore #{source}"
    warn "Reason: #{e.message}"
  end

  else
    puts "WOULD RESTORE: #{source}"
  end
end

if apply && !completed_entries.empty?
  remaining_history = history.reject do |entry|
    completed_entries.any? do |completed|
      completed == entry
    end
  end

  temp_history = "#{history_file}.tmp-#{SecureRandom.hex(8)}"

  begin
    File.write(temp_history, JSON.pretty_generate(remaining_history))
    File.rename(temp_history, history_file)

    puts "History updated: #{history_file}"
  rescue IOError, SystemCallError => e
    had_error = true
    warn "History update failed: #{e.message}"

    completed_entries.reverse_each do |entry|
      source = File.expand_path(entry["source"])
      destination = File.expand_path(entry["destination"])

      begin
        if File.exist?(destination) || File.symlink?(destination) ||
            !File.file?(source) || File.symlink?(source)
          warn "ROLLBACK SKIPPED: #{source}"
          warn "MANUAL RECOVERY REQUIRED: Check #{source} and #{destination}"
          next
        end

        unless File.realpath(source).start_with?(prefix) &&
            File.realpath(File.dirname(destination)).start_with?(prefix)
          warn "ROLLBACK SKIPPED: Unsafe path"
          warn "MANUAL RECOVERY REQUIRED: Check #{source} and #{destination}"
          next
        end

        File.link(source, destination)
        File.unlink(source)

        puts "ROLLED BACK: #{destination}"

      rescue SystemCallError => rollback_error
        warn "ROLLBACK FAILED: #{source}: #{rollback_error.message}"
        warn "MANUAL RECOVERY REQUIRED: Check #{source} and #{destination}"
      end
    end

  ensure
    File.delete(temp_history) if File.exist?(temp_history)
  end
end

exit 1 if had_error
