package internal

// Options holds configuration options for the course service
type Options struct {
	DbName     string `toml:"DB_NAME"`
	DbUser     string `toml:"DB_USER"`
	DbPassword string `toml:"DB_PASSWORD"`
}
