// Read-only diagnostics for the charging keys selected by the helper.
package main

import (
	"fmt"
	"github.com/charlie0129/batt/pkg/smc"
)

func main() {
	c := smc.New()
	if err := c.Open(); err != nil {
		panic(err)
	}
	defer c.Close()
	for _, k := range []string{"CH0B", "CH0C", "CHTE", "CH0I", "CH0J", "CHIE", "AC-W", "bfF0"} {
		v, e := c.Read(k)
		fmt.Printf("%s present=%t value=%x error=%v\n", k, c.HasKey(k), v.Bytes, e)
	}
}
