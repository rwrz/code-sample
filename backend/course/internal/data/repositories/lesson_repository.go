package repositories

import (
	"context"
	"database/sql"
	"log/slog"

	"github.com/aarondl/sqlboiler/v4/boil"
	"github.com/eko/gocache/lib/v4/cache"
	"github.com/eko/gocache/lib/v4/store"
	"github.com/samber/do"

	cache2 "github.com/yodsoft/code-sample/backend/common/cache"
	db2 "github.com/yodsoft/code-sample/backend/common/db"
	"github.com/yodsoft/code-sample/backend/common/db/tx"
	"github.com/yodsoft/code-sample/backend/course/db/models"
	"github.com/yodsoft/code-sample/backend/course/internal/domain/repositories"
)

type lessonRepository struct {
	db          *sql.DB
	doneCtx     context.Context
	logger      *slog.Logger
	txManager   tx.TransactionManager
	lessonCache cache.CacheInterface[*models.Lesson]
}

func NewLessonRepository(di *do.Injector) (repositories.ILessonRepository, error) {
	return &lessonRepository{
		db:          do.MustInvoke[db2.Service](di).GetDB(),
		doneCtx:     do.MustInvokeNamed[context.Context](di, "doneCtx"),
		logger:      do.MustInvoke[*slog.Logger](di).With("repository", "ILessonRepository"),
		txManager:   do.MustInvoke[tx.TransactionManager](di),
		lessonCache: cache2.NewDbCache[*models.Lesson](do.MustInvoke[store.StoreInterface](di)),
	}, nil
}

func lessonTag(lessonID string) *cache2.Tag {
	return cache2.NewTag(repositories.LessonTag(lessonID))
}

func (r *lessonRepository) GetById(ctx context.Context, params *repositories.GetByIdParams) (*models.Lesson, error) {
	logger := r.logger.With(params.GetLoggerParams()...)
	cacheKey := params.GetCacheKey()

	// Try cache first
	cacheCtx, cacheCtxCancel := context.WithTimeout(ctx, cache2.DefaultCacheTimeout)
	defer cacheCtxCancel()

	cachedResponse, err := r.lessonCache.Get(cacheCtx, cacheKey)
	if err == nil {
		logger.Debug("cache hit", "key", cacheKey)
		return cachedResponse, nil
	}

	logger.Debug("cache miss", "key", cacheKey)

	var entity *models.Lesson

	dbCtx, cancelCtx := context.WithTimeout(ctx, db2.DefaultDbTimeout)
	defer cancelCtx()

	err = r.txManager.ExecuteTx(dbCtx, r.db, func(txCtx context.Context, tx *sql.Tx) error {
		var txErr error
		entity, txErr = models.Lessons(
			models.LessonWhere.ID.EQ(params.LessonID),
		).One(txCtx, tx)
		return txErr
	})

	if err != nil {
		if err != sql.ErrNoRows {
			logger.Error("error querying lesson by ID", "err", err)
		}
		return nil, err
	}

	// Cache the result
	cacheSetCtx, cacheSetCancel := context.WithTimeout(r.doneCtx, cache2.DefaultCacheTimeout)
	defer cacheSetCancel()

	setErr := r.lessonCache.Set(cacheSetCtx, cacheKey, entity, lessonTag(params.LessonID).Tags())
	if setErr != nil {
		logger.Error("error setting cache", "err", setErr)
	}

	return entity, nil
}

func (r *lessonRepository) Upsert(ctx context.Context, lesson *models.Lesson) error {
	logger := r.logger.With("method", "Upsert", "lesson_id", lesson.ID)

	dbCtx, cancelCtx := context.WithTimeout(ctx, db2.DefaultDbTimeout)
	defer cancelCtx()

	err := r.txManager.ExecuteTx(dbCtx, r.db, func(txCtx context.Context, tx *sql.Tx) error {
		return lesson.Upsert(txCtx, tx, true, nil, boil.Infer(), boil.Infer())
	})

	if err != nil {
		logger.Error("error upserting lesson", "err", err)
		return err
	}

	// Invalidate cache after successful upsert
	r.invalidateCache(logger, lesson.ID)

	return nil
}

func (r *lessonRepository) invalidateCache(logger *slog.Logger, lessonID string) {
	invalidateCtx, cancelInvalidate := context.WithTimeout(r.doneCtx, cache2.DefaultCacheTimeout)
	defer cancelInvalidate()

	err := r.lessonCache.Invalidate(invalidateCtx, lessonTag(lessonID).InvalidateTags())
	if err != nil {
		logger.Error("error invalidating lesson cache", "err", err, "tag", "LessonTag")
	}
}
