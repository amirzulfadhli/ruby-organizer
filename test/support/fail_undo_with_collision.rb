module FailUndoWithCollision
  def write(path, *args, **kwargs)
    if File.basename(path.to_s).start_with?(".ruby_history.json.tmp-")
      folder = File.dirname(path.to_s)
      destination = File.join(folder, "Documents", "report.pdf")\

      File.write(destination, "new external data")

      raise IOError, "Simulated history failure with destination collision"
    end

    super
  end
end

File.singleton_class.prepend(FailUndoWithCollision)