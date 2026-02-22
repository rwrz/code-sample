package course

import (
	"context"

	"github.com/ServiceWeaver/weaver"
	"github.com/samber/do"

	"github.com/yodsoft/code-sample/backend/common/cache"
	db2 "github.com/yodsoft/code-sample/backend/common/db"
	"github.com/yodsoft/code-sample/backend/common/db/tx"
	"github.com/yodsoft/code-sample/backend/common/logging"
	"github.com/yodsoft/code-sample/backend/common/metadata"
	"github.com/yodsoft/code-sample/backend/course/internal"
	dataCommands "github.com/yodsoft/code-sample/backend/course/internal/data/commands"
	dataQueries "github.com/yodsoft/code-sample/backend/course/internal/data/queries"
	dataRepositories "github.com/yodsoft/code-sample/backend/course/internal/data/repositories"
	domainCommands "github.com/yodsoft/code-sample/backend/course/internal/domain/commands"
	domainQueries "github.com/yodsoft/code-sample/backend/course/internal/domain/queries"
)

func NewCourse() Course {
	return &courseImpl{}
}

// Implementation of the course component.
type courseImpl struct {
	// weaver
	weaver.Implements[Course]
	weaver.WithConfig[internal.Options]

	// deps
	di *do.Injector

	// Commands
	upsertLessonCommand domainCommands.IUpsertLessonCommandExecutor

	// Queries
	getLessonQuery domainQueries.IGetLessonQueryExecutor
}

func (c *courseImpl) Init(ctx context.Context) error {
	// DI
	di := do.New()

	// Add the context to the DI
	do.ProvideNamedValue(di, "doneCtx", ctx)

	// Add the config options to the DI
	opts := c.Config()
	do.ProvideValue(di, opts)

	// create a logger for this service
	logger := logging.CommonLogger(ctx).With("service", "course")
	do.ProvideValue(di, logger)

	// Initialize the DB service
	db2.ProvideDBVariables(di, opts.DbName, opts.DbUser, opts.DbPassword)
	do.Provide(di, db2.NewBoilService)

	// Initialize the transaction manager
	do.Provide(di, tx.NewCRDBTransactionManager)

	// Initialize the cache store
	do.Provide(di, cache.NewClientOption)
	do.Provide(di, cache.NewCacheStore)

	// Register repositories
	do.Provide(di, dataRepositories.NewLessonRepository)

	// Register use cases
	do.Provide(di, dataCommands.NewUpsertLessonCommand)
	do.Provide(di, dataQueries.NewGetLessonQuery)

	// Store DI reference
	c.di = di

	// Get executor instances
	c.upsertLessonCommand = dataCommands.NewUpsertLessonCommandExecutor(di)
	c.getLessonQuery = dataQueries.NewGetLessonQueryExecutor(di)

	return nil
}

func (c *courseImpl) GetLesson(ctx context.Context, meta metadata.RequestMetadata, req *GetLessonRequest) (*GetLessonResponse, error) {
	return c.getLessonQuery.Execute(ctx, meta, req)
}

func (c *courseImpl) UpsertLesson(ctx context.Context, meta metadata.RequestMetadata, req *UpsertLessonRequest) (*UpsertLessonResponse, error) {
	return c.upsertLessonCommand.Execute(ctx, meta, req)
}
