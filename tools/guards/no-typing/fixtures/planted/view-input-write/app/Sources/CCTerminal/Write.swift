// Writes Return to the terminal's own descriptor.
func enter(_ fd: Int32) { var byte: UInt8 = 13; _ = write(fd, &byte, 1) }
