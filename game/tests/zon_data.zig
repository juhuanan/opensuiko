const std = @import("std");
const field = @import("field");

test "embedded ZON inn rules validate" {
    const inn = field.inn.embedded();
    try inn.validate();
}
